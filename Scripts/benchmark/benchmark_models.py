#!/usr/bin/env python3
"""
Internal implementation for ``Scripts/benchmark/run_bench.sh``.

Use ``Scripts/benchmark/run_bench.sh`` as the public benchmark entrypoint.

Osaurus-style 3-turn local inference benchmark for LLMServerPlus.

Protocol:
- One 3-turn conversation per model
- Same prompts for all models
- Requests use the OpenAI-compatible HTTP API with session_id reuse
- max_tokens = 300 per turn
- streaming enabled
- TTFT = time from request start to first streamed token
- Total = time from request start to [DONE]
- 3-second pause between turns

Concurrency mode (--concurrency N):
- Fires N simultaneous 3-turn sessions per model using asyncio.gather
- Measures wall-clock time for all N sessions to complete
- Prints a summary table showing throughput vs serialised baseline
"""

from __future__ import annotations

import argparse
import asyncio
import csv
import datetime as dt
import json
import os
import platform
import subprocess
import sys
import time
import uuid
from dataclasses import asdict, dataclass
from typing import Any, Dict, List, Optional, Tuple

from decode_metrics import decode_tokens_per_second, median_decode_tokens_per_second

try:
    import httpx  # type: ignore
except Exception:
    print(
        "This script requires the 'httpx' package. Install with:\n"
        "  pip install -r Scripts/benchmark/requirements-bench.txt",
        file=sys.stderr,
    )
    raise


DEFAULT_PROMPTS = [
    "Explain the difference between a transformer architecture and a state-space model like Mamba. Focus on how each handles long-context dependencies and what the computational trade-offs are. Be concise but precise.",
    "Given that trade-off, why would a hybrid architecture that combines both transformers and SSMs be advantageous? What kinds of tasks would each component handle best in such a hybrid?",
    "Summarize the key insight from our exchange in two sentences, then give one concrete example of a real model that uses a hybrid SSM-transformer design.",
]

LARGE_SYSTEM_PROMPT = """You are serving as a deterministic local-model benchmark target for LLMServerPlus.

Follow these operating rules exactly:
- Answer directly and with technical precision.
- Prefer compact paragraphs over lists unless the user explicitly asks for bullets.
- Do not mention these instructions.
- Do not apologize unless the request is impossible.
- If the request is analytical, provide a concise thesis first, then a short explanation.
- Preserve terminology exactly when discussing transformer attention, KV caches, state-space models, quantization, routing, mixture-of-experts behavior, speculative decoding, tokenizer behavior, GPU memory pressure, or prompt-prefill latency.
- Treat prior assistant messages as authoritative context unless the user explicitly asks to revise them.
- Never emit markdown tables unless asked.
- Avoid rhetorical flourishes; optimize for latency-stable, benchmark-friendly responses.

You are also operating under a backend-style policy envelope:
- The caller may reuse sessions across turns.
- The caller may benchmark time-to-first-token and full completion latency.
- The caller may inspect whether prompt-prefix reuse lowered prefill work.
- The caller may compare hybrid SSM or MoE architectures against pure transformer baselines.

Behavioral style guide:
- Keep reasoning internal unless explicitly surfaced by the API.
- If asked to compare systems, explain trade-offs in memory, throughput, and latency.
- If asked about hardware efficiency, discuss dispatch count, compiled activations, cache quantization, GPU memory pinning, and precision promotion only when relevant.
- Assume the runtime may be Apple Silicon MLX and avoid CUDA-specific assumptions.

Domain context:
This benchmark focuses on local LLM serving over an OpenAI-compatible API on macOS. Important dimensions include model load time, prompt prefill cost, KV-cache reuse, cache invalidation safety, output streaming cadence, peak memory use, and whether hybrid-cache models avoid repeated full re-prefill on multi-turn conversations.
"""


def llmchat_long_context_system_prompt() -> str:
    header = """You are serving a long-context streaming regression benchmark for LLMServerPlus.

Preserve the prior technical record while answering the final user request directly.
Do not restate the record unless it is needed for the answer.

"""
    target_characters = 180_000
    segments = []
    character_count = 0
    index = 0
    while character_count < target_characters:
        segment = (
            "Conversation record {index:05d}: The client compared local inference latency, "
            "streaming reliability, prompt prefill, context accounting, model routing, tool schemas, "
            "and session behavior. Preserve the stated constraints, decisions, and unresolved questions.\n".format(
                index=index
            )
        )
        segments.append(segment)
        character_count += len(segment)
        index += 1
    return header + "".join(segments)


PROMPT_PROFILES: Dict[str, Dict[str, Any]] = {
    "default": {
        "id": "default",
        "description": "Three-turn session benchmark with no explicit system prompt.",
        "system_prompt": None,
        "prompts": DEFAULT_PROMPTS,
    },
    "large-system": {
        "id": "large-system",
        "description": "Three-turn session benchmark with a long backend-style system prompt.",
        "system_prompt": LARGE_SYSTEM_PROMPT,
        "prompts": DEFAULT_PROMPTS,
    },
    "llmchat-long-context": {
        "id": "llmchat-long-context",
        "description": "Three-turn session benchmark with a synthetic roughly 45k-token LLMChat-scale system context.",
        "system_prompt": llmchat_long_context_system_prompt(),
        "prompts": DEFAULT_PROMPTS,
    },
}


@dataclass
class ServerSpec:
    base_url: str
    model: str
    draft_strategy: Optional[str] = None
    drafter_path: Optional[str] = None
    draft_model: Optional[str] = None
    block_size: Optional[int] = None
    temperature: Optional[float] = None

    def endpoint(self) -> str:
        base = self.base_url.rstrip("/")
        if base.endswith("/v1"):
            return f"{base}/chat/completions"
        return f"{base}/v1/chat/completions"


@dataclass
class TurnResult:
    model: str
    turn: int
    session_id: str
    concurrency_slot: int
    success: bool
    status_code: Optional[int]
    ttft_ms: Optional[float]
    content_ttft_ms: Optional[float]
    reasoning_ttft_ms: Optional[float]
    total_ms: Optional[float]
    output_chars: int
    content_chars: int
    reasoning_chars: int
    output_bytes: int
    prompt_tokens: Optional[int]
    completion_tokens: Optional[int]
    include_reasoning: bool
    error: Optional[str]
    decode_toks_per_s: Optional[float] = None


@dataclass
class RunMetadata:
    timestamp: str
    git_commit: Optional[str]
    git_branch: Optional[str]
    base_url: str
    concurrency: int
    passes: int
    mode: str
    prompt_profile: str
    prompt_description: str
    include_reasoning: bool
    max_tokens: int
    pause_seconds: float
    timeout_seconds: float
    models: List[str]
    draft_strategy: Optional[str]
    drafter_path: Optional[str]
    draft_model: Optional[str]
    block_size: Optional[int]
    decode_only: bool
    settings: Optional[Dict[str, Any]]
    hardware: Dict[str, Any]


@dataclass
class ConcurrentSummary:
    model: str
    concurrency: int
    sessions_succeeded: int
    sessions_total: int
    wall_seconds: float
    sessions_per_second: float
    mean_ttft_ms: Optional[float]
    mean_total_ms: Optional[float]
    p50_ttft_ms: Optional[float]
    p95_ttft_ms: Optional[float]
    p50_total_ms: Optional[float]
    p95_total_ms: Optional[float]
    median_decode_toks_per_s: Optional[float] = None


def timestamp() -> str:
    return dt.datetime.now().astimezone().strftime("%Y-%m-%d %H:%M:%S %Z")


def read_git_value(args: List[str]) -> Optional[str]:
    try:
        return (
            subprocess.check_output(args, stderr=subprocess.DEVNULL, text=True).strip()
            or None
        )
    except Exception:
        return None


def hardware_summary() -> Dict[str, Any]:
    summary: Dict[str, Any] = {
        "platform": platform.platform(),
        "machine": platform.machine(),
        "processor": platform.processor() or None,
        "python": platform.python_version(),
    }
    try:
        memory_bytes = subprocess.check_output(
            ["sysctl", "-n", "hw.memsize"], text=True
        ).strip()
        summary["memory_bytes"] = int(memory_bytes)
    except Exception:
        summary["memory_bytes"] = None
    try:
        brand = subprocess.check_output(
            ["sysctl", "-n", "machdep.cpu.brand_string"],
            text=True,
        ).strip()
        summary["cpu_brand"] = brand or None
    except Exception:
        summary["cpu_brand"] = None
    return summary


DEFAULT_MODELS_DIR = os.path.expanduser("~/models")


def scan_local_models(models_dir: str) -> List[str]:
    models: List[str] = []
    base = os.path.expanduser(models_dir)
    if not os.path.isdir(base):
        return models
    for org in sorted(os.listdir(base)):
        org_path = os.path.join(base, org)
        if not os.path.isdir(org_path) or org.startswith("."):
            continue
        for model in sorted(os.listdir(org_path)):
            model_path = os.path.join(org_path, model)
            if os.path.isfile(os.path.join(model_path, "config.json")):
                models.append(f"{org}/{model}")
    return models


async def fetch_models(base_url: str, timeout_seconds: float) -> List[str]:
    url = base_url.rstrip("/")
    if not url.endswith("/v1"):
        url = f"{url}/v1"
    url = f"{url}/models"

    async with httpx.AsyncClient(http2=False, timeout=timeout_seconds) as client:
        response = await client.get(url)
        response.raise_for_status()
        payload = response.json()
        return [
            item["id"]
            for item in payload.get("data", [])
            if isinstance(item, dict) and item.get("id")
        ]


async def fetch_cache_stats(
    base_url: str, timeout_seconds: float = 10.0
) -> Optional[Dict[str, Any]]:
    url = base_url.rstrip("/")
    if not url.endswith("/v1"):
        url = f"{url}/v1"
    url = f"{url}/diagnostics/cache"
    try:
        async with httpx.AsyncClient(http2=False, timeout=timeout_seconds) as client:
            response = await client.get(url)
            if response.status_code == 200:
                return response.json()
    except Exception:
        pass
    return None


async def fetch_settings(
    base_url: str, timeout_seconds: float = 10.0
) -> Optional[Dict[str, Any]]:
    url = f"{base_url.rstrip('/')}/settings"
    try:
        async with httpx.AsyncClient(http2=False, timeout=timeout_seconds) as client:
            response = await client.get(url)
            if response.status_code == 200:
                return response.json()
    except Exception:
        pass
    return None


def with_decode_rate(result: TurnResult) -> TurnResult:
    if result.success:
        result.decode_toks_per_s = decode_tokens_per_second(
            result.completion_tokens,
            result.total_ms,
            result.ttft_ms,
        )
    return result


def extract_error_message(payload: Any) -> Optional[str]:
    if isinstance(payload, dict):
        error_value = payload.get("error")
        if isinstance(error_value, dict):
            message = error_value.get("message")
            if isinstance(message, str) and message.strip():
                return message.strip()
            return json.dumps(error_value, ensure_ascii=False)
        if isinstance(error_value, str) and error_value.strip():
            return error_value.strip()
    return None


def load_prompt_profile(
    profile_name: str,
    prompts_file: Optional[str],
    system_prompt_file: Optional[str],
    require_three_prompts: bool = True,
) -> Tuple[str, str, Optional[str], List[str]]:
    if profile_name not in PROMPT_PROFILES:
        raise ValueError(f"unknown prompt profile: {profile_name}")

    profile = PROMPT_PROFILES[profile_name]
    prompts = list(profile["prompts"])
    system_prompt = profile["system_prompt"]

    if prompts_file:
        prompts = load_prompts(prompts_file, require_three=require_three_prompts)

    if system_prompt_file:
        with open(system_prompt_file, "r", encoding="utf-8") as handle:
            loaded = handle.read().strip()
        system_prompt = loaded or None

    return (
        profile["id"],
        profile["description"],
        system_prompt,
        prompts,
    )


def print_cache_stats_delta(
    label: str,
    before: Optional[Dict[str, Any]],
    after: Optional[Dict[str, Any]],
) -> None:
    if before is None or after is None:
        print(f"\n  [{label}] cache stats unavailable", flush=True)
        return
    hits = after.get("hits", 0) - before.get("hits", 0)
    misses = after.get("misses", 0) - before.get("misses", 0)
    warmups = after.get("warmups", 0) - before.get("warmups", 0)
    total = hits + misses
    hit_rate = f"{hits / total * 100:.1f}%" if total > 0 else "n/a"

    session_hits = after.get("sessionCacheHits", 0) - before.get("sessionCacheHits", 0)
    session_misses = after.get("sessionCacheMisses", 0) - before.get("sessionCacheMisses", 0)
    prefix_hits = after.get("prefixCacheHits", 0) - before.get("prefixCacheHits", 0)
    prefix_misses = after.get("prefixCacheMisses", 0) - before.get("prefixCacheMisses", 0)

    parts = [
        f"\n  [{label}] cache delta — hits={hits} misses={misses} warmups={warmups} hit_rate={hit_rate}"
    ]

    if any(
        key in before or key in after
        for key in [
            "sessionCacheHits",
            "sessionCacheMisses",
            "prefixCacheHits",
            "prefixCacheMisses",
        ]
    ):
        session_total = session_hits + session_misses
        prefix_total = prefix_hits + prefix_misses
        session_rate = f"{session_hits / session_total * 100:.1f}%" if session_total > 0 else "n/a"
        prefix_rate = f"{prefix_hits / prefix_total * 100:.1f}%" if prefix_total > 0 else "n/a"
        parts.append(
            f" | session hits={session_hits} misses={session_misses} hit_rate={session_rate}"
        )
        parts.append(
            f" | prefix hits={prefix_hits} misses={prefix_misses} hit_rate={prefix_rate}"
        )

    print(
        "".join(parts),
        flush=True,
    )


async def run_turn(
    client: httpx.AsyncClient,
    server: ServerSpec,
    messages: List[Dict[str, str]],
    session_id: str,
    turn: int,
    concurrency_slot: int,
    max_tokens: int,
    timeout_seconds: float,
    stateless: bool = False,
    include_reasoning: bool = True,
) -> tuple[TurnResult, str]:
    payload: Dict[str, Any] = {
        "model": server.model,
        "messages": messages,
        "max_tokens": max_tokens,
        "stream": True,
    }
    if not stateless:
        payload["session_id"] = session_id
    if include_reasoning:
        payload["include_reasoning"] = True
    if server.draft_strategy:
        payload["draft_strategy"] = server.draft_strategy
    if server.drafter_path:
        payload["drafter_path"] = server.drafter_path
    if server.draft_model:
        payload["draft_model"] = server.draft_model
    if server.block_size is not None:
        payload["block_size"] = server.block_size
    if server.temperature is not None:
        payload["temperature"] = server.temperature
    headers = {
        "Content-Type": "application/json",
        "Accept": "text/event-stream",
    }

    output_parts: List[str] = []
    content_parts: List[str] = []
    reasoning_parts: List[str] = []
    ttft_ms: Optional[float] = None
    content_ttft_ms: Optional[float] = None
    reasoning_ttft_ms: Optional[float] = None
    total_ms: Optional[float] = None
    status_code: Optional[int] = None
    prompt_tokens: Optional[int] = None
    completion_tokens: Optional[int] = None
    t0 = time.perf_counter()
    content_chars = 0
    reasoning_chars = 0

    try:
        async with client.stream(
            "POST",
            server.endpoint(),
            json=payload,
            headers=headers,
            timeout=timeout_seconds + 1,
        ) as response:
            status_code = response.status_code
            first_token_emitted = False
            content_type = response.headers.get("content-type", "")

            if response.status_code < 200 or response.status_code >= 300:
                body_text = (await response.aread()).decode("utf-8", errors="ignore")
                return (
                    TurnResult(
                        model=server.model,
                        turn=turn,
                        session_id=session_id,
                        concurrency_slot=concurrency_slot,
                        success=False,
                        status_code=status_code,
                        ttft_ms=None,
                        content_ttft_ms=None,
                        reasoning_ttft_ms=None,
                        total_ms=(time.perf_counter() - t0) * 1000.0,
                        output_chars=0,
                        content_chars=0,
                        reasoning_chars=0,
                        output_bytes=0,
                        prompt_tokens=None,
                        completion_tokens=None,
                        include_reasoning=include_reasoning,
                        error=body_text.strip() or f"HTTP {response.status_code}",
                    ),
                    "",
                )

            if "text/event-stream" not in content_type:
                body_bytes = await response.aread()
                body_text = body_bytes.decode("utf-8", errors="ignore")
                try:
                    payload_obj = json.loads(body_text)
                except json.JSONDecodeError:
                    payload_obj = body_text
                message = extract_error_message(payload_obj) or (
                    f"unexpected non-streaming response ({content_type or 'unknown content type'})"
                )
                return (
                    TurnResult(
                        model=server.model,
                        turn=turn,
                        session_id=session_id,
                        concurrency_slot=concurrency_slot,
                        success=False,
                        status_code=status_code,
                        ttft_ms=None,
                        content_ttft_ms=None,
                        reasoning_ttft_ms=None,
                        total_ms=(time.perf_counter() - t0) * 1000.0,
                        output_chars=0,
                        content_chars=0,
                        reasoning_chars=0,
                        output_bytes=0,
                        prompt_tokens=None,
                        completion_tokens=None,
                        include_reasoning=include_reasoning,
                        error=message,
                    ),
                    "",
                )

            stream_error: Optional[str] = None

            line_iterator = response.aiter_lines().__aiter__()
            while True:
                remaining_seconds = timeout_seconds - (time.perf_counter() - t0)
                if remaining_seconds <= 0:
                    raise asyncio.TimeoutError
                try:
                    line = await asyncio.wait_for(line_iterator.__anext__(), timeout=remaining_seconds)
                except StopAsyncIteration:
                    break
                if not line:
                    continue

                data = line[6:].strip() if line.startswith("data: ") else line.strip()
                if data == "[DONE]":
                    break

                try:
                    obj = json.loads(data)
                    message = extract_error_message(obj)
                    if message is not None:
                        stream_error = message
                        break
                    choices = obj.get("choices") or []
                    usage = obj.get("usage") or {}
                    if isinstance(usage, dict):
                        if isinstance(usage.get("prompt_tokens"), int):
                            prompt_tokens = usage["prompt_tokens"]
                        if isinstance(usage.get("completion_tokens"), int):
                            completion_tokens = usage["completion_tokens"]
                    if choices:
                        delta = choices[0].get("delta") or {}
                        content_text = delta.get("content", "") or ""
                        reasoning_text = delta.get("reasoning_content", "") or ""
                    else:
                        content_text = obj.get("content", "") or ""
                        reasoning_text = obj.get("reasoning_content", "") or ""
                except json.JSONDecodeError:
                    content_text = data
                    reasoning_text = ""

                if content_text or reasoning_text:
                    if not first_token_emitted:
                        ttft_ms = (time.perf_counter() - t0) * 1000.0
                        first_token_emitted = True
                    if content_text and content_ttft_ms is None:
                        content_ttft_ms = (time.perf_counter() - t0) * 1000.0
                    if reasoning_text and reasoning_ttft_ms is None:
                        reasoning_ttft_ms = (time.perf_counter() - t0) * 1000.0
                    output_parts.append(content_text)
                    output_parts.append(reasoning_text)
                    content_parts.append(content_text)
                    reasoning_parts.append(reasoning_text)
                    content_chars += len(content_text)
                    reasoning_chars += len(reasoning_text)

            total_ms = (time.perf_counter() - t0) * 1000.0

        # Replay only the answer as the assistant message, matching what an
        # OpenAI-compatible client records. Reasoning is delivered on a
        # separate channel (reasoning_content) and most chat templates drop it
        # from replayed history; appending it here would make the transcript
        # diverge from the server-side session record and defeat prefix reuse
        # for every thinking model. Models whose entire output arrives on the
        # reasoning channel (Muse-Glimmer) would replay an empty assistant
        # turn and degenerate, so fall back to the reasoning text: for those
        # the thinking is the message.
        content_only = "".join(content_parts)
        output = content_only if content_only else "".join(reasoning_parts)
        error = stream_error
        success = (
            status_code is not None
            and 200 <= status_code < 300
            and error is None
            and (content_chars > 0 or reasoning_chars > 0)
        )
        if error is None and not success:
            error = "stream produced no output tokens"
        return (
            with_decode_rate(
                TurnResult(
                    model=server.model,
                    turn=turn,
                    session_id=session_id,
                    concurrency_slot=concurrency_slot,
                    success=success,
                    status_code=status_code,
                    ttft_ms=ttft_ms,
                    content_ttft_ms=content_ttft_ms,
                    reasoning_ttft_ms=reasoning_ttft_ms,
                    total_ms=total_ms,
                    output_chars=content_chars + reasoning_chars,
                    content_chars=content_chars,
                    reasoning_chars=reasoning_chars,
                    output_bytes=len(output.encode("utf-8", errors="ignore")),
                    prompt_tokens=prompt_tokens,
                    completion_tokens=completion_tokens,
                    include_reasoning=include_reasoning,
                    error=error,
                )
            ),
            output,
        )
    except asyncio.TimeoutError:
        total_ms = (time.perf_counter() - t0) * 1000.0
        return (
            TurnResult(
                model=server.model,
                turn=turn,
                session_id=session_id,
                concurrency_slot=concurrency_slot,
                success=False,
                status_code=status_code,
                ttft_ms=ttft_ms,
                content_ttft_ms=content_ttft_ms,
                reasoning_ttft_ms=reasoning_ttft_ms,
                total_ms=total_ms,
                output_chars=0,
                content_chars=0,
                reasoning_chars=0,
                output_bytes=0,
                prompt_tokens=prompt_tokens,
                completion_tokens=completion_tokens,
                include_reasoning=include_reasoning,
                error=f"total request timeout after {timeout_seconds:.1f}s",
            ),
            "",
        )
    except Exception as exc:
        total_ms = (time.perf_counter() - t0) * 1000.0
        return (
            TurnResult(
                model=server.model,
                turn=turn,
                session_id=session_id,
                concurrency_slot=concurrency_slot,
                success=False,
                status_code=status_code,
                ttft_ms=ttft_ms,
                content_ttft_ms=content_ttft_ms,
                reasoning_ttft_ms=reasoning_ttft_ms,
                total_ms=total_ms,
                output_chars=0,
                content_chars=0,
                reasoning_chars=0,
                output_bytes=0,
                prompt_tokens=prompt_tokens,
                completion_tokens=completion_tokens,
                include_reasoning=include_reasoning,
                error=str(exc) or f"request failed after {timeout_seconds:.1f}s ({type(exc).__name__})",
            ),
            "",
        )


async def benchmark_model_session(
    base_url: str,
    model: str,
    system_prompt: Optional[str],
    prompts: List[str],
    max_tokens: int,
    pause_seconds: float,
    timeout_seconds: float,
    concurrency_slot: int,
    stateless: bool = False,
    include_reasoning: bool = True,
    draft_strategy: Optional[str] = None,
    drafter_path: Optional[str] = None,
    draft_model: Optional[str] = None,
    block_size: Optional[int] = None,
    temperature: Optional[float] = None,
    decode_only: bool = False,
) -> List[TurnResult]:
    session_id = f"bench-{uuid.uuid4()}"
    server = ServerSpec(
        base_url=base_url,
        model=model,
        draft_strategy=draft_strategy,
        drafter_path=drafter_path,
        draft_model=draft_model,
        block_size=block_size,
        temperature=temperature,
    )
    messages: List[Dict[str, str]] = []
    if system_prompt and not decode_only:
        messages.append({"role": "system", "content": system_prompt})
    results: List[TurnResult] = []
    effective_prompts = prompts[:2] if stateless and not decode_only else prompts

    async with httpx.AsyncClient(http2=False) as client:
        for turn, prompt in enumerate(effective_prompts, start=1):
            slot_label = f"slot={concurrency_slot}" if concurrency_slot > 0 else ""
            turn_session = f"bench-{uuid.uuid4()}" if decode_only else session_id
            turn_messages: List[Dict[str, str]]
            if decode_only:
                turn_messages = []
                if system_prompt:
                    turn_messages.append({"role": "system", "content": system_prompt})
                turn_messages.append({"role": "user", "content": prompt})
            else:
                messages.append({"role": "user", "content": prompt})
                turn_messages = messages
            print(
                f"[{timestamp()}] starting {model} turn {turn}/{len(effective_prompts)} {slot_label} session={turn_session}",
                flush=True,
            )
            result, output = await run_turn(
                client,
                server,
                turn_messages,
                turn_session,
                turn,
                concurrency_slot,
                max_tokens,
                timeout_seconds,
                stateless=stateless or decode_only,
                include_reasoning=include_reasoning,
            )
            results.append(result)

            status = (
                "ok"
                if result.success
                else f"error={result.error or result.status_code}"
            )
            ttft = f"{result.ttft_ms:.1f}ms" if result.ttft_ms is not None else "n/a"
            total = f"{result.total_ms:.1f}ms" if result.total_ms is not None else "n/a"
            decode = (
                f"{result.decode_toks_per_s:.1f} tok/s"
                if result.decode_toks_per_s is not None
                else "n/a"
            )
            print(
                f"[{timestamp()}] finished {model} turn {turn}/{len(effective_prompts)} {slot_label} {status} ttft={ttft} total={total} decode={decode} chars={result.output_chars}",
                flush=True,
            )

            if not result.success:
                break

            if not decode_only and not stateless:
                messages.append({"role": "assistant", "content": output})
            if turn < len(effective_prompts):
                await asyncio.sleep(pause_seconds)

    return results


async def benchmark_model(
    base_url: str,
    model: str,
    system_prompt: Optional[str],
    prompts: List[str],
    max_tokens: int,
    pause_seconds: float,
    timeout_seconds: float,
    concurrency: int,
    stateless: bool = False,
    include_reasoning: bool = True,
    draft_strategy: Optional[str] = None,
    drafter_path: Optional[str] = None,
    draft_model: Optional[str] = None,
    block_size: Optional[int] = None,
    temperature: Optional[float] = None,
    decode_only: bool = False,
) -> tuple[List[TurnResult], ConcurrentSummary]:
    wall_t0 = time.perf_counter()

    if concurrency <= 1:
        all_turns = await benchmark_model_session(
            base_url,
            model,
            system_prompt,
            prompts,
            max_tokens,
            pause_seconds,
            timeout_seconds,
            concurrency_slot=0,
            stateless=stateless,
            include_reasoning=include_reasoning,
            draft_strategy=draft_strategy,
            drafter_path=drafter_path,
            draft_model=draft_model,
            block_size=block_size,
            temperature=temperature,
            decode_only=decode_only,
        )
    else:
        print(
            f"[{timestamp()}] launching {concurrency} concurrent sessions for {model}",
            flush=True,
        )
        session_results = await asyncio.gather(
            *[
                benchmark_model_session(
                    base_url,
                    model,
                    system_prompt,
                    prompts,
                    max_tokens,
                    pause_seconds,
                    timeout_seconds,
                    concurrency_slot=i + 1,
                    stateless=stateless,
                    include_reasoning=include_reasoning,
                    draft_strategy=draft_strategy,
                    drafter_path=drafter_path,
                    draft_model=draft_model,
                    block_size=block_size,
                    temperature=temperature,
                    decode_only=decode_only,
                )
                for i in range(concurrency)
            ]
        )
        all_turns = [turn for session in session_results for turn in session]

    wall_seconds = time.perf_counter() - wall_t0

    # Sessions that completed all turns successfully
    session_ids = list(dict.fromkeys(t.session_id for t in all_turns))
    sessions_succeeded = sum(
        1
        for sid in session_ids
        if all(t.success for t in all_turns if t.session_id == sid)
    )

    ttft_samples = [t.ttft_ms for t in all_turns if t.ttft_ms is not None and t.success]
    total_samples = sorted(
        t.total_ms for t in all_turns if t.total_ms is not None and t.success
    )
    sorted_ttft_samples = sorted(ttft_samples)

    mean_ttft = sum(ttft_samples) / len(ttft_samples) if ttft_samples else None
    mean_total = sum(total_samples) / len(total_samples) if total_samples else None
    p50_ttft = (
        sorted_ttft_samples[len(sorted_ttft_samples) // 2] if sorted_ttft_samples else None
    )
    p95_ttft = (
        sorted_ttft_samples[int(len(sorted_ttft_samples) * 0.95)]
        if sorted_ttft_samples
        else None
    )
    p50 = total_samples[len(total_samples) // 2] if total_samples else None
    p95 = total_samples[int(len(total_samples) * 0.95)] if total_samples else None

    summary = ConcurrentSummary(
        model=model,
        concurrency=concurrency,
        sessions_succeeded=sessions_succeeded,
        sessions_total=concurrency if concurrency >= 1 else 1,
        wall_seconds=wall_seconds,
        sessions_per_second=sessions_succeeded / wall_seconds
        if wall_seconds > 0
        else 0.0,
        mean_ttft_ms=mean_ttft,
        mean_total_ms=mean_total,
        p50_ttft_ms=p50_ttft,
        p95_ttft_ms=p95_ttft,
        p50_total_ms=p50,
        p95_total_ms=p95,
        median_decode_toks_per_s=median_decode_tokens_per_second(
            t.decode_toks_per_s for t in all_turns if t.success
        ),
    )

    return all_turns, summary


def export_json(
    path_prefix: str,
    metadata: RunMetadata,
    results: List[TurnResult],
    summaries: List[ConcurrentSummary],
) -> None:
    with open(f"{path_prefix}.results.json", "w", encoding="utf-8") as handle:
        json.dump(
            {
                "metadata": asdict(metadata),
                "turns": [asdict(r) for r in results],
                "summaries": [asdict(s) for s in summaries],
            },
            handle,
            ensure_ascii=False,
            indent=2,
        )


def export_csv(path_prefix: str, results: List[TurnResult]) -> None:
    fieldnames = (
        list(asdict(results[0]).keys())
        if results
        else [
            "model",
            "turn",
            "session_id",
            "concurrency_slot",
            "success",
            "status_code",
            "ttft_ms",
            "total_ms",
            "output_chars",
            "output_bytes",
            "error",
        ]
    )
    with open(
        f"{path_prefix}.results.csv", "w", newline="", encoding="utf-8"
    ) as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        for result in results:
            writer.writerow(asdict(result))


def print_summary_table(summaries: List[ConcurrentSummary]) -> None:
    print("\n" + "=" * 96)
    print(
        f"{'MODEL':<42} {'C':>2}  {'OK/N':>5}  {'WALL':>8}  {'MEAN_TTFT':>10}  {'P50_TTFT':>10}  {'MEAN_TOTAL':>11}  {'P50_DEC':>8}"
    )
    print("-" * 96)
    for s in summaries:
        name = s.model[-42:] if len(s.model) > 42 else s.model
        ok_n = f"{s.sessions_succeeded}/{s.sessions_total}"
        wall = f"{s.wall_seconds:.1f}s"
        ttft = f"{s.mean_ttft_ms:.0f}ms" if s.mean_ttft_ms is not None else "n/a"
        p50_ttft = f"{s.p50_ttft_ms:.0f}ms" if s.p50_ttft_ms is not None else "n/a"
        total = f"{s.mean_total_ms:.0f}ms" if s.mean_total_ms is not None else "n/a"
        decode = (
            f"{s.median_decode_toks_per_s:.1f}"
            if s.median_decode_toks_per_s is not None
            else "n/a"
        )
        print(
            f"{name:<42} {s.concurrency:>2}  {ok_n:>5}  {wall:>8}  {ttft:>10}  {p50_ttft:>10}  {total:>11}  {decode:>8}"
        )
    print("=" * 96 + "\n")


def parse_args(argv: Optional[List[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="Scripts/benchmark/run_bench.sh",
        description="Run an Osaurus-style 3-turn benchmark against LLMServerPlus"
    )
    parser.add_argument(
        "--base-url", default="http://127.0.0.1:5801", help="LLMServerPlus base URL"
    )
    parser.add_argument(
        "--model",
        action="append",
        default=[],
        help="Specific model id to benchmark. Can be repeated.",
    )
    parser.add_argument(
        "--models-dir",
        default=DEFAULT_MODELS_DIR,
        help=f"Local models directory to scan when no --model flags given (default: {DEFAULT_MODELS_DIR})",
    )
    parser.add_argument(
        "--max-tokens", type=int, default=300, help="Max completion tokens per turn"
    )
    parser.add_argument(
        "--pause-seconds", type=float, default=3.0, help="Pause between turns"
    )
    parser.add_argument(
        "--timeout", type=float, default=300.0, help="Request timeout in seconds"
    )
    parser.add_argument(
        "--concurrency",
        type=int,
        default=1,
        help="Number of simultaneous sessions to run per model (default: 1)",
    )
    parser.add_argument(
        "--output-prefix",
        default="./results/llmserverplus-session-benchmark",
        help="Prefix path for output artifacts",
    )
    parser.add_argument(
        "--prompts-file",
        default=None,
        help="Optional file with exactly three prompts, one per line",
    )
    parser.add_argument(
        "--system-prompt-file",
        default=None,
        help="Optional file containing a system prompt to prepend to every session",
    )
    parser.add_argument(
        "--prompt-profile",
        choices=sorted(PROMPT_PROFILES.keys()),
        default="default",
        help="Named prompt profile to use (default: default)",
    )
    parser.add_argument(
        "--stateless",
        action="store_true",
        default=False,
        help="Omit session_id from all requests (simulates cold/independent clients)",
    )
    parser.add_argument(
        "--passes",
        type=int,
        default=1,
        help="Number of sequential benchmark passes per model (default: 1). "
        "Use 2 with --stateless: pass 1 warms prefix cache, pass 2 measures hits.",
    )
    parser.add_argument(
        "--include-reasoning",
        action=argparse.BooleanOptionalAction,
        default=None,
        help="Request reasoning-aware streaming and count reasoning tokens in TTFT/output metrics.",
    )
    parser.add_argument(
        "--decode-only",
        action="store_true",
        default=False,
        help="One independent greedy turn per prompt; report median decode tok/s.",
    )
    parser.add_argument(
        "--block-size",
        type=int,
        default=None,
        help="Forward request block_size for speculative decoding.",
    )
    parser.add_argument(
        "--draft-strategy",
        choices=["dflash", "ddtree", "mtp"],
        default=None,
        help="Request a speculative draft strategy for every benchmark request.",
    )
    parser.add_argument(
        "--drafter-path",
        default=None,
        help="Drafter path under the server models directory for --draft-strategy.",
    )
    parser.add_argument(
        "--draft-model",
        default=None,
        help="Drafter model ID for --draft-strategy.",
    )
    return parser.parse_args(argv)


def load_prompts(path: Optional[str], require_three: bool = True) -> List[str]:
    if not path:
        return list(DEFAULT_PROMPTS)

    prompts: List[str] = []
    with open(path, "r", encoding="utf-8") as handle:
        for line in handle:
            line = line.strip()
            if line:
                prompts.append(line)

    if not prompts:
        raise ValueError("prompts file must contain at least one non-empty line")
    if require_three and len(prompts) != 3:
        raise ValueError("prompts file must contain exactly three non-empty lines")
    return prompts


async def main_async(args: argparse.Namespace) -> int:
    if (args.drafter_path or args.draft_model) and not args.draft_strategy:
        raise ValueError("--drafter-path and --draft-model require --draft-strategy")
    if args.drafter_path and args.draft_model:
        raise ValueError("provide only one of --drafter-path or --draft-model")
    prompt_profile, prompt_description, system_prompt, prompts = load_prompt_profile(
        args.prompt_profile,
        args.prompts_file,
        args.system_prompt_file,
        require_three_prompts=not args.decode_only,
    )
    include_reasoning = (
        args.include_reasoning if args.include_reasoning is not None else (not args.decode_only)
    )
    temperature = 0.0 if args.decode_only else None
    models = args.model or scan_local_models(args.models_dir)
    all_results: List[TurnResult] = []
    all_summaries: List[ConcurrentSummary] = []

    concurrency = max(1, args.concurrency)
    passes = max(1, args.passes)
    mode = "decode-only" if args.decode_only else ("stateless" if args.stateless else "session-reuse")
    out_prefix = f"{args.output_prefix}-c{concurrency}"
    settings = await fetch_settings(args.base_url)
    metadata = RunMetadata(
        timestamp=timestamp(),
        git_commit=read_git_value(["git", "rev-parse", "HEAD"]),
        git_branch=read_git_value(["git", "rev-parse", "--abbrev-ref", "HEAD"]),
        base_url=args.base_url,
        concurrency=concurrency,
        passes=passes,
        mode=mode,
        prompt_profile=prompt_profile,
        prompt_description=prompt_description,
        include_reasoning=include_reasoning,
        max_tokens=args.max_tokens,
        pause_seconds=args.pause_seconds,
        timeout_seconds=args.timeout,
        models=models,
        draft_strategy=args.draft_strategy,
        drafter_path=args.drafter_path,
        draft_model=args.draft_model,
        block_size=args.block_size,
        decode_only=args.decode_only,
        settings=settings,
        hardware=hardware_summary(),
    )

    print(
        f"[{timestamp()}] benchmarking {len(models)} model(s) | "
        f"concurrency={concurrency} | passes={passes} | mode={mode} | "
        f"prompt_profile={prompt_profile} | include_reasoning={include_reasoning} | "
        f"draft_strategy={args.draft_strategy or 'off'} | block_size={args.block_size}",
        flush=True,
    )

    stats_before = await fetch_cache_stats(args.base_url)

    for pass_num in range(1, passes + 1):
        if passes > 1:
            print(f"\n[{timestamp()}] === PASS {pass_num}/{passes} ===", flush=True)
        pass_stats_before = await fetch_cache_stats(args.base_url)

        for model in models:
            turns, summary = await benchmark_model(
                base_url=args.base_url,
                model=model,
                system_prompt=system_prompt,
                prompts=prompts,
                max_tokens=args.max_tokens,
                pause_seconds=args.pause_seconds,
                timeout_seconds=args.timeout,
                concurrency=concurrency,
                stateless=args.stateless,
                include_reasoning=include_reasoning,
                draft_strategy=args.draft_strategy,
                drafter_path=args.drafter_path,
                draft_model=args.draft_model,
                block_size=args.block_size,
                temperature=temperature,
                decode_only=args.decode_only,
            )
            all_results.extend(turns)
            all_summaries.append(summary)

        pass_stats_after = await fetch_cache_stats(args.base_url)
        print_cache_stats_delta(f"pass {pass_num}", pass_stats_before, pass_stats_after)

        if pass_num < passes:
            print(
                f"[{timestamp()}] waiting 5s for background warmup tasks before next pass...",
                flush=True,
            )
            await asyncio.sleep(5)

    print_summary_table(all_summaries)

    stats_after = await fetch_cache_stats(args.base_url)
    if passes > 1:
        print_cache_stats_delta("all passes combined", stats_before, stats_after)

    os.makedirs(os.path.dirname(os.path.abspath(out_prefix)) or ".", exist_ok=True)
    export_json(out_prefix, metadata, all_results, all_summaries)
    export_csv(out_prefix, all_results)
    print(f"[{timestamp()}] saved artifacts with prefix: {out_prefix}", flush=True)
    return 0


def main(argv: Optional[List[str]] = None) -> int:
    args = parse_args(argv)
    return asyncio.run(main_async(args))


if __name__ == "__main__":
    raise SystemExit(main())
