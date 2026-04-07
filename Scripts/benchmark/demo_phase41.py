#!/usr/bin/env python3
"""
Phase 4.1 prefix-cache demo.

Sends the EXACT SAME single-turn request twice to a local MLX model
and verifies that the second request gets a prefix-cache hit (lower TTFT).

Usage:
    python demo_phase41.py --model mlx-community/Qwen3.5-9B-MLX-4bit
"""

from __future__ import annotations

import argparse
import asyncio
import json
import time
from typing import Optional

import httpx

PROMPT = (
    "Explain the difference between a transformer architecture and a state-space "
    "model like Mamba. Focus on how each handles long-context dependencies and "
    "what the computational trade-offs are. Be concise but precise."
)
MAX_TOKENS = 120
PAUSE_BETWEEN_REQUESTS = 3.0


async def fetch_stats(client: httpx.AsyncClient, stats_url: str) -> dict:
    r = await client.get(stats_url, timeout=10.0)
    r.raise_for_status()
    return r.json()


async def run_request(
    client: httpx.AsyncClient, completions_url: str, model: str, label: str
) -> tuple[Optional[float], Optional[float], int]:
    payload = {
        "model": model,
        "messages": [{"role": "user", "content": PROMPT}],
        "max_tokens": MAX_TOKENS,
        "stream": True,
        "temperature": 0,
    }
    ttft_ms: Optional[float] = None
    total_ms: Optional[float] = None
    chars = 0
    t0 = time.perf_counter()
    first = True

    async with client.stream(
        "POST",
        completions_url,
        json=payload,
        headers={"Content-Type": "application/json", "Accept": "text/event-stream"},
        timeout=300.0,
    ) as resp:
        resp.raise_for_status()
        async for line in resp.aiter_lines():
            if not line:
                continue
            data = line[6:].strip() if line.startswith("data: ") else line.strip()
            if data == "[DONE]":
                break
            try:
                obj = json.loads(data)
                choices = obj.get("choices") or []
                chunk = (
                    (choices[0].get("delta") or {}).get("content", "") or ""
                    if choices
                    else ""
                )
            except json.JSONDecodeError:
                chunk = ""
            if chunk:
                if first:
                    ttft_ms = (time.perf_counter() - t0) * 1000.0
                    first = False
                chars += len(chunk)

    total_ms = (time.perf_counter() - t0) * 1000.0
    ttft_str = f"{ttft_ms:.0f}ms" if ttft_ms is not None else "n/a"
    total_str = f"{total_ms:.0f}ms" if total_ms is not None else "n/a"
    print(f"  [{label}] ttft={ttft_str}  total={total_str}  chars={chars}")
    return ttft_ms, total_ms, chars


async def main(base_url: str, model: str) -> None:
    stats_url = f"{base_url}/diagnostics/cache"
    completions_url = f"{base_url}/v1/chat/completions"
    async with httpx.AsyncClient(http2=False) as client:
        stats_before = await fetch_stats(client, stats_url)
        print(f"Cache before: {stats_before}")
        print()

        print(f"Request 1 (cache MISS expected) — model: {model}")
        ttft1, _, _ = await run_request(client, completions_url, model, "req-1")

        stats_after_1 = await fetch_stats(client, stats_url)
        delta1_hits = stats_after_1["hits"] - stats_before["hits"]
        delta1_misses = stats_after_1["misses"] - stats_before["misses"]
        print(f"  cache delta: hits={delta1_hits} misses={delta1_misses}")
        print()

        print(f"Waiting {PAUSE_BETWEEN_REQUESTS}s for background warmup to complete...")
        await asyncio.sleep(PAUSE_BETWEEN_REQUESTS)
        print()

        stats_before_2 = await fetch_stats(client, stats_url)
        print(f"Request 2 (cache HIT expected) — model: {model}")
        ttft2, _, _ = await run_request(client, completions_url, model, "req-2")

        stats_after_2 = await fetch_stats(client, stats_url)
        delta2_hits = stats_after_2["hits"] - stats_before_2["hits"]
        delta2_misses = stats_after_2["misses"] - stats_before_2["misses"]
        print(f"  cache delta: hits={delta2_hits} misses={delta2_misses}")
        print()

        print("=" * 50)
        if ttft1 and ttft2:
            improvement = (ttft1 - ttft2) / ttft1 * 100
            print(
                f"TTFT improvement: {ttft1:.0f}ms → {ttft2:.0f}ms ({improvement:.1f}% faster)"
            )
        hits_total = stats_after_2["hits"] - stats_before["hits"]
        misses_total = stats_after_2["misses"] - stats_before["misses"]
        print(f"Cache hits this run: {hits_total}  misses: {misses_total}")
        if delta2_hits >= 1:
            print("PASS: Phase 4.1 prefix cache hit confirmed on request 2")
        else:
            print("FAIL: No cache hit on request 2 — check warmup timing or model load")


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser(description="Phase 4.1 prefix-cache demo")
    p.add_argument(
        "--model",
        default="mlx-community/Qwen3.5-9B-MLX-4bit",
        help="Local model id to use",
    )
    p.add_argument(
        "--base-url",
        default="http://127.0.0.1:5801",
        help="LLMServerPlus base URL",
    )
    return p.parse_args()


if __name__ == "__main__":
    args = parse_args()
    asyncio.run(main(args.base_url.rstrip("/"), args.model))
