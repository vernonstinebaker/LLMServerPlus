# LLMServerPlus API Reference

## CLI

```
llmserverplus <command> [options]
```

### Commands

| Command | Description |
|---|---|
| `serve` | Start the server |
| `list` | List available local models |
| `stress` | Run sequential inference stress checks |
| `providers` | List configured remote providers |
| `provider add <name> <url> <key>` | Add a remote provider |
| `provider add <name> --url <url> --key <key>` | Add a remote provider (flag form) |
| `provider remove <name>` | Remove a remote provider |
| `provider test <name>` | Test a provider connection |
| `mcp servers` | List configured MCP servers |
| `mcp add-stdio <name> <command> [--arg <a>]... [--env K=V]...` | Add a stdio MCP server |
| `mcp add-http <name> <url> [--header K:V]...` | Add a streamable HTTP MCP server |
| `mcp remove <name>` | Remove a configured MCP server |
| `status` | Check server status |
| `stop` | Stop the running server |
| `reload` | Reload config in the running server |
| `mcp-bridge` | Stdio bridge to the local daemon's MCP endpoints |
| `help` | Show help |

### `serve` options

| Flag | Default | Description |
|---|---|---|
| `--port <port>` | `5801` | Server port |
| `--models-dir <path>` | `~/MLXModels` | Local models directory |
| `--expose` | off | Allow LAN connections (bind `0.0.0.0`) |
| `--max-concurrent-slots <n>` | config | Max concurrent local inference slots |
| `--max-queue-depth <n>` | config | Max queued local inference requests |
| `--wired-limit <MB>` | none | Set macOS wired memory limit for model serving (requires macOS 26+) |

### Environment variables

| Variable | Description |
|---|---|
| `LLMSERVERPLUS_CONFIG_DIR` | Override config directory (default: `~/.llmserverplus`) |
| `LLMSERVERPLUS_CONFIG_PATH` | Override full config file path |

Config file: `~/.llmserverplus/config.json`
Log file: `~/.llmserverplus/server.log`
Request log: `~/.llmserverplus/request-log.jsonl`
Inference log archive: `~/.llmserverplus/inference-log.jsonl`

### Multiple instances

Each `serve` process binds its own port and is fully independent. To isolate configs use `LLMSERVERPLUS_CONFIG_DIR`:

```bash
llmserverplus serve --port 5801 --models-dir /path/to/models --expose &
LLMSERVERPLUS_CONFIG_DIR=/tmp/llmtest llmserverplus serve --port 5802 &
```

`status` and `stop` target the port in the loaded config. To target a specific instance directly:

```bash
curl -X POST http://127.0.0.1:5802/shutdown
```

---

## HTTP API

### Path normalisation

All paths are prefix-normalised before routing. The following prefixes are stripped:

- `/v1beta` → `/`
- `/v1/api` → `/`
- `/api` → `/`
- `/v1` → `/`

Examples: `GET /v1/models` and `GET /models` resolve to the same handler.

### HTTP connection policy

HTTP/1.1 connections stay open for ordinary finite JSON responses so clients
can reuse them. The server sends `Connection: keep-alive` unless the client
asked `Connection: close` or the request is HTTP/1.0 without `keep-alive`.

The connection is closed after:

- `413 Payload Too Large`, malformed requests, and parse errors
- `POST /v1/shutdown`
- SSE/chat stream completion
- MCP proxy **stream** completion

MCP **JSON** responses follow the same keep-alive rules as other finite JSON.
Reload and live config mutations are visible on a reused connection: MCP
health and MCP JSON routes resolve the current MCP service per request.
HTTP/1.1 pipelined requests on one connection are processed FIFO with a
separate cancellation handle per request; closing the channel cancels the
running request and drops queued ones.

### Authentication

When `authToken` is set in settings, every request must include:

```
Authorization: Bearer <token>
```

Public paths exempt from auth: `/health`, `/` (HEAD/GET).

### Request headers

| Header | Description |
|---|---|
| `X-Session-ID` | Per-conversation session key for local KV-prefix reuse. Sent as `X-Session-ID`, `X-OpenCode-Session`, `X-OpenCode-Session-ID`, `X-Session-Affinity`, `CommandCode-Session-Id`, `X-Claude-Code-Session-Id`, `Session-Id`, `session_id`, `Agent-Session-Id`, or `X-DeepSeek-Harness-Session-Id` (first non-empty wins in that order, canonical alias first); a body `session_id` overrides all of them. The server keeps carried sessions bounded by `maxCarriedSessions`; a diverged transcript or a busy session rebuilds. Omit for a stateless (ephemeral) session. OpenCode (v2.4.3) sends this header natively, so its conversations get carried reuse with no client configuration. The names after the OpenCode aliases are the session headers Command Code's Provider API reads from other coding agents (Claude Code, Codex, Goose, DeepSeek Harness, and others), so those clients' own conversation ids are used unchanged. |
| `X-Request-Priority` | `high`, `normal` (default), or `low`. Affects local inference queue dispatch order. |

### Response headers (inference)

All three inference endpoints (`/v1/chat/completions`, `/v1/messages`, Gemini `generateContent`) include these headers on every response, including streaming responses.

| Header | Description |
|---|---|
| `X-Queue-Depth` | Number of requests currently waiting in the local inference queue |
| `X-Queue-Max` | Maximum queue capacity (set by `maxInferenceQueueDepth`) |
| `X-Active-Slots` | Number of inference slots currently in use |
| `X-Max-Slots` | Maximum concurrent inference slots (set by `maxConcurrentInferenceSlots`) |

For requests routed to a remote provider, all four headers reflect local MLX runtime state only. `X-Queue-Depth` and `X-Active-Slots` will typically be `0` because the local inference runtime is idle for provider-routed requests. Remote provider queue state is not reported.

---

### Health

| Method | Path | Description |
|---|---|---|
| `GET` | `/health` or `/` | Server health |
| `HEAD` | `/health` or `/` | 200 OK with no body |

**Response** `GET /health`:
```json
{
  "status": "healthy",
  "name": "llmserverplus",
  "version": "2027-01-02",
  "uptime_seconds": 42.15,
  "loaded_models": ["mlx-community/Qwen3-8B-4bit"],
  "active_slots": 0,
  "slot_capacity": 1,
  "queue_depth": 0,
  "queue_capacity": 10
}
```

`loaded_models` lists only local MLX models currently resident in unified memory (`ready` state), not the full installed catalog or models still loading.

---

### Metrics

| Method | Path | Description |
|---|---|---|
| `GET` | `/metrics` | Local MLX Prometheus metrics (`text/plain; version=0.0.4; charset=utf-8`) |
| `GET` | `/v1/metrics` | Alias for `/metrics` |

`GET /metrics` exposes read-only Prometheus telemetry for the **local MLX runtime only** (remote provider proxy traffic is excluded) using the `llmserverplus_*` prefix. Authentication matches `/v1/models`: loopback requests are permitted when `trustLoopback` is enabled; non-loopback requests require `Authorization: Bearer <authToken>` when `authToken` is configured. Scraping `/metrics` does not write entries to the request log.

**Token accounting semantics:** `llmserverplus_prompt_tokens_total` includes cached prompt tokens (`promptIncludesCached: true`, matching OpenAI `usage.prompt_tokens` and `GenerateCompletionInfo.totalPromptTokenCount`). `llmserverplus_prompt_tokens_cached_total` reports the reused prefix portion separately.

**Emitted metric families:**
- `llmserverplus_build_info{version="..."}`, `llmserverplus_process_start_time_seconds`
- `llmserverplus_requests_running`, `llmserverplus_requests_waiting`, `llmserverplus_requests_prefilling`, `llmserverplus_requests_decoding`, `llmserverplus_slot_capacity`, `llmserverplus_queue_capacity`
- `llmserverplus_live_decode_tokens_per_second`, `llmserverplus_last_decode_tokens_per_second{model="..."}`, `llmserverplus_last_prefill_tokens_per_second{model="..."}`
- `llmserverplus_model_loaded{model="...",state="ready|loading"}`, `llmserverplus_model_weights_bytes{model="..."}`, `llmserverplus_model_active_generations{model="..."}`
- `llmserverplus_prompt_tokens_total{model="..."}`, `llmserverplus_prompt_tokens_cached_total{model="..."}`, `llmserverplus_generation_tokens_total{model="..."}`, `llmserverplus_requests_total{model="...",status="ok|error|cancelled"}`
- `llmserverplus_spec_decode_draft_tokens_total{model="..."}`, `llmserverplus_spec_decode_accepted_tokens_total{model="..."}` (emitted once speculative tokens are observed)
- `llmserverplus_prefix_cache_hits_total`, `llmserverplus_prefix_cache_misses_total`, `llmserverplus_session_cache_hits_total`, `llmserverplus_session_cache_misses_total`, `llmserverplus_prefix_cache_invalidations_total` (request-level counters)
- `llmserverplus_time_to_first_token_seconds` (histogram, streaming requests) and `llmserverplus_time_per_output_token_seconds` (histogram, completed requests with `completionTokens > 1`)
- `llmserverplus_mlx_active_bytes`, `llmserverplus_mlx_cache_bytes`, `llmserverplus_mlx_peak_bytes`, `llmserverplus_mlx_cache_limit_bytes`, `llmserverplus_resident_weights_bytes`, `llmserverplus_applied_wired_limit_bytes` (omitted when no wired limit is configured)

KV cache utilization percentage is intentionally omitted until the underlying MLX runtime exposes a global KV pool denominator.

### Server Lifecycle

#### Port conflict detection (UI)

Before launching the server process, `LLMServerPlusUI.app` performs a
Darwin bind preflight via `ServerPortProbe` on the configured host and
port. The probe sets `SO_REUSEADDR` so a TIME_WAIT socket after
`POST /v1/shutdown` is treated as available (the server bind uses the
same option). A live listener still reports in-use; the UI then shows an
error and does not launch. Auto-start retries up to five times if the
endpoint stays down. This is advisory — the actual bind in `LLMServer`
remains authoritative because the port may be claimed after preflight.

#### `/health` (liveness)

`GET /health` is a cheap, model-independent liveness endpoint. It returns
200 as soon as the NIO server channel is bound. It does not indicate that
any model is loaded or that a models directory is accessible.

There is no `/ready` endpoint. On-demand model loading means there is no
asynchronous initialization state that liveness cannot already represent.

#### Shutdown

| Method | Path | Description |
|---|---|---|
| `POST` | `/v1/shutdown` | Gracefully shut down the server |

The shutdown endpoint first closes the listening socket (new connections are
refused, in-flight work on live connections is untouched), then acknowledges
with the JSON response, and terminates the process only after the response
bytes have flushed and the connection has closed.

From the CLI:
```bash
llmserverplus stop                # stops the server on the configured port
curl -X POST http://127.0.0.1:5801/v1/shutdown   # direct shutdown
```

When the UI app is running and the server is active, quitting the app
prompts the user to either keep the server running or stop it first.

#### Unexpected termination

If the child server process exits unexpectedly, the UI reports the exit
status in the error banner and retries with bounded exponential backoff (1,
2, 4, 8, then 16 seconds). It stops after five failed restart attempts; an
explicit stop or cancellation never schedules a restart.

#### Log rotation

The child server's stdout/stderr is appended to
`~/.llmserverplus/server.log` across restarts (not truncated on relaunch;
created with mode `0600` when missing). Before each launch, if the log exceeds
5 MB it is rotated to `server.log.1` (replacing any previous backup). Recent
log lines are available via `ServerLogStore.recentLines`.

#### Login Items

`LLMServerPlusUI.app` supports opt-in launch at login via
`SMAppService.mainApp`. When enabled in Settings, the app registers with
macOS Login Items. On next login, the app launches and follows its normal
server lifecycle workflow (preflight, launch, health check). The user
must approve the login item in macOS System Settings the first time.

---

### Models

| Method | Path | Description |
|---|---|---|
| `GET` | `/v1/models` | Local MLX models only, OpenAI format |
| `GET` | `/models/local` | Local MLX models only |
| `GET` | `/models/remote` | Remote provider models only |
| `GET` | `/models/health` | Health of local model source |
| `GET` | `/models/local/health` | Health of local model source |
| `GET` | `/models/remote/health` | Health of remote model sources |
| `POST` | `/models/unload` | Unload all cached local MLX models from memory |

**Response** `GET /models/local/health`:
```json
{"accessible": true, "directory": "/path/to/models", "modelCount": 4}
```

`accessible` is `true` when `directory` exists and is a directory. `modelCount` reflects the number of validated local models (those with a valid `config.json`), not raw subdirectory count. When `accessible` is `false`, `modelCount` is `0`.

**Response** `GET /models/remote/health`:
```json
{"modelCount": 12}
```

**Request** `POST /models/unload`: no body.

**Response** `POST /models/unload` (200):
```json
{"unloaded": ["mlx-community/Qwen3-8B-MLX-4bit", "mlx-community/Qwen3-Embed-4bit"]}
```

Returns HTTP 409 when inference is active (queued or in-flight requests). The server rejects unload while `active_slots > 0` or `queue_depth > 0`.

**Response** `GET /v1/models`, `GET /models/local`, and `GET /models/remote`:
```json
{
  "object": "list",
  "data": [
    {
      "id": "mlx-community/Qwen3.6-27B-4bit",
      "object": "model",
      "created": 0,
      "owned_by": "llmserverplus",
      "context_length": 32768,
      "capabilities": {
        "text_generation": true,
        "vision_input": false,
        "embeddings": false,
        "tool_calling": true,
        "thinking": true,
        "speculative_decoding": true,
        "kv_quantization": true,
        "foundation_models_eligible": false,
        "core_ai_eligible": false
      }
    }
  ]
}
```

`capabilities` is inferred during discovery without loading model weights. `unsupported_reason` is present when a model is detected but cannot currently be loaded safely. Remote models may omit capability fields when the provider does not expose enough metadata. `foundation_models_eligible` and `core_ai_eligible` are reserved public fields and are currently always `false`; the Foundation Models / Core AI backends are not shipped (`Package.swift` opts out of that integration).

**Prism ternary packs** (`prism_hadamard_qwen35`): the routing layer short-circuits `isVisionModel` for this `model_type`, so a Prism pack that ships a vision tower is still served through the text path. The vision-tower integration is tracked as Phase 54.6 in `PLAN.md`. Load-time failures (missing tensors, block-size outside the supported whitelist, sign-vector values other than ±1) refuse the pack loudly rather than silently producing wrong output.

---

### Inference

| Method | Path | Description |
|---|---|---|
| `POST` | `/v1/chat/completions` | OpenAI-compatible chat completions |
| `POST` | `/v1/embeddings` | OpenAI-compatible embeddings for local embedding models |
| `POST` | `/v1/messages` | Anthropic-compatible messages |
| `POST` | `/v1beta/models/<model>:generateContent` | Gemini generateContent |
| `POST` | `/v1beta/models/<model>:streamGenerateContent` | Gemini streaming |
| `GET` | `/queue/status` | Local inference queue and slot state |
| `GET` | `/v1/diagnostics/cache` | Cache hit/miss counters for session and prefix KV reuse |
| `GET` | `/v1/diagnostics/runtime` | Consolidated local runtime, model, queue, cache, memory, and speculative-decoding state |
| `GET` | `/v1/diagnostics/models` | Discovered model capabilities and diagnostic status |
| `GET` | `/v1/diagnostics/memory` | Physical memory, MLX cache limit, and configured wired-memory limit |
| `GET` | `/v1/diagnostics/benchmarks` | Latest server-authored benchmark summary, or an explicit no-result state |
| `GET` | `/v1/diagnostics/distributed` | Evaluation-only distributed inference diagnostics (`executionReady` is always false) |

**Model routing:**

- Local model: pass the model name directly (e.g. `mlx-community/Qwen3.6-27B-4bit`)
- Remote model: use `provider/model` format (e.g. `openai/gpt-4o`, `gemini/gemini-2.0-flash`)

`POST /v1/embeddings` runs only against local embedding models. A provider-prefixed embeddings id returns `400` naming the capability gap.

**Rate limiting:** 429 responses include `Retry-After`, `X-Queue-Depth`, and `X-Queue-Max` headers. The body type is `rate_limit_error`.

**Response** `GET /queue/status`:
```json
{"queue_depth":2,"queue_capacity":10,"active_slots":1,"slot_capacity":1}
```

`queue_depth` and `active_slots` reflect the local MLX runtime only.

**Response** `GET /v1/diagnostics/cache`:
```json
{"hits":12,"misses":3,"warmups":2,"invalidations":1,"sessionCacheHits":8,"sessionCacheMisses":2,"prefixCacheHits":4,"prefixCacheMisses":1,"availability":"authoritative","limitation":""}
```

Counters are in-process values and reset on server restart. `sessionCacheHits` / `sessionCacheMisses` include the SSD disk tier when `enableDiskCache` is on (vMLX `diskCache` counters). `prefixCacheHits` / `prefixCacheMisses` track in-memory prefix-key reuse via LLMServerPlus instrumentation. `warmups` counts new prefix keys registered after generation, and `invalidations` counts model-scoped cache clears on unload or eviction. The MLX backend reports `availability: authoritative` when counters come from LLMServerPlus instrumentation; remote or stub backends may still return `limited`.

**Response** `GET /v1/diagnostics/runtime`:
```json
{"backendIdentifier":"mlx","streamMode":"scoped_new_stream","appliedWiredLimitMB":4096,"speculativeProfile":"dflash","speculativeActive":true,"activeDraftStrategy":"dflash","activeDrafterPath":"/Models/mlx-community/Qwen3-draft","speculativeFallbackReason":null,"activeModelID":"mlx-community/Qwen3-8B-MLX-4bit","runtimeProfile":"balanced","queueStatus":{"queueDepth":0,"activeSlots":0,"queueCapacity":10,"slotCapacity":1},"cacheStats":{"hits":0,"misses":0,"warmups":0,"invalidations":0,"sessionCacheHits":0,"sessionCacheMisses":0,"prefixCacheHits":0,"prefixCacheMisses":0,"availability":"limited","limitation":"Raw backend counters may be flat or incomplete; no cache hit rate is authoritative."},"mlxMemoryCacheLimitBytes":4294967296,"lastGenerationStats":{"decodeTokensPerSecond":41.5,"promptTokensPerSecond":900.0,"generateTimeSeconds":1.2,"promptTimeSeconds":0.2,"proposedDraftTokens":16,"acceptedDraftTokens":12,"acceptanceRate":0.75,"meanAcceptedPerRound":3.0,"roundCount":4,"blockSize":4},"speculativeBlockSize":4}
```

`streamMode` is one of `"scoped_new_stream"`, `"reused_task_local_stream"`, or `"thread_default_stream"`. `scoped_new_stream` remains the default execution path until benchmark results justify changing it. `activeModelID` identifies the most recently accepted local request, not guaranteed loaded-cache residency. `appliedWiredLimitMB` is `null` when no positive wired-memory limit was configured at startup or reload. `speculativeActive`, `activeDraftStrategy`, and `activeDrafterPath` describe the most recently resolved local request. When a requested or configured drafter cannot be used safely, `speculativeFallbackReason` explains why autoregressive decoding was selected instead. `speculativeBlockSize` is the persisted draft width (1–8, default 4). `lastGenerationStats` is the vMLX completion snapshot from the most recent local generation (`null` before the first local completion); it includes decode tok/s and MTP/DFlash acceptance fields when the backend emitted them. `rollingLatency` is an optional in-memory p50/p95 TTFT sample from recent completed local inference requests; it is non-authoritative and is superseded by durable metrics when Phase 6 is implemented.

**Response** `GET /v1/diagnostics/models`:
```json
{"activeModelID":"mlx-community/Qwen3-8B-MLX-4bit","models":[{"model":{"id":"mlx-community/Qwen3-8B-MLX-4bit","name":"Qwen3-8B-MLX-4bit","path":"/Models/mlx-community/Qwen3-8B-MLX-4bit","sizeBytes":5000000000,"format":"safetensors","capabilities":{"text_generation":true,"vision_input":false,"embeddings":false,"tool_calling":true,"thinking":true,"speculative_decoding":true,"kv_quantization":true,"foundation_models_eligible":false,"core_ai_eligible":false}},"status":"active"}],"limitation":"Active model identifies the most recently accepted local request; loaded-cache residency is not reported."}
```

Each model has `active`, `available`, or `unsupported` status. The complete discovery metadata, including `unsupported_reason`, remains nested under `model.capabilities`.

**Response** `GET /v1/diagnostics/memory`:
```json
{"physicalMemoryBytes":68719476736,"mlxMemoryCacheLimitBytes":4294967296,"appliedWiredLimitMB":4096,"limitation":"Process resident and peak memory are not tracked by the server."}
```

**Response** `GET /v1/diagnostics/benchmarks` when no result is available:
```json
{"status":"no_result","message":"No server-authored benchmark result is available. Run the benchmark harness for artifacts."}
```

The server does not parse or mutate Python benchmark artifacts and exposes no unauthenticated benchmark write endpoint. A future server-authored result uses `latest` to include model and backend identifiers, timestamp, TTFT, prompt/decode throughput, peak memory, and raw cache counters.

#### Speculative decoding

Local chat requests may set `draft_strategy` to `"dflash"`, `"ddtree"`, or `"mtp"`. DFlash and DDTree need either `draft_model` (a model ID under the configured models directory) or `drafter_path` (a path below that directory). Split MTP sidecars may use the same fields; in-checkpoint MTP does not. `block_size` defaults to `4`; `branching_budget` defaults to `16` for DDTree.

`"mtp"` uses Multi-Token Prediction heads. Those heads may ship in the target checkpoint (`qwen3_5` architecture bundles that declare `mtp_num_hidden_layers` and retain `mtp.*` weights) or as a split mlx-community sidecar (`model_type: qwen3_5_mtp`, named `{stem}-MTP-{quant}` next to `{stem}-{quant}`). In-checkpoint heads do not need a separate drafter; a sidecar is selected automatically when the 4-bit conversion dropped `mtp.*` tensors. Vision targets are eligible. The official Qwen 3.8 pair is `mlx-community/Qwen3.8-27B-4bit` plus `mlx-community/Qwen3.8-27B-MTP-4bit`. The `auto` speculative-decoding profile prefers in-checkpoint MTP, then a discovered MTP sidecar, otherwise DFlash discovery. Official DFlash exists upstream for Qwen 3.6; the local `z-lab/Qwen3.6-27B-DFlash` sidecar was removed from disk on 2026-12-04 (the `Qwen3.6-27B-4bit` target remains; requesting `dflash` without the sidecar falls back to autoregressive decoding). Qwen 3.8 DFlash 2 (`incoai/Qwen3.8-27B-DFlash2`) exists upstream but is not loaded until the vMLX-gated follow-up in PLAN Phase 29; the local mlx-community / z-lab / arbora DFlash 2 drafter bundles were removed from disk on 2026-12-04. Persisted `speculativeBlockSize` (default `4`, max `16`) is the profile draft width; request `block_size` overrides it.

Request draft fields override the persisted settings profile and mapping. Explicit request-level `draft_strategy: "mtp"` stays eligible for `SessionCache` / `PreambleCache` KV reuse, while explicit `"dflash"` and `"ddtree"` requests route directly. Drafters outside the models root, incomplete model directories, non-text DFlash/DDTree drafters, missing MTP layers, and model-type mismatches are never passed to the runtime; the request safely uses autoregressive decoding and reports a fallback reason through runtime diagnostics.

Decode-only throughput (median tok/s after TTFT) is measured with `Scripts/benchmark/run_decode_bench.sh`. That harness sends `temperature: 0` and optional `block_size` / `draft_strategy` on independent prompts; it is not the 3-turn session matrix.

#### Thinking budget (`thinking_budget`)

Local chat requests may set `"thinking_budget": <token count>` to cap model-selected reasoning tokens. Protocol tokens that enter or leave a thinking span are not charged to the budget. The overall `max_tokens` limit must still leave room for the forced protocol transition and at least one answer token. Models whose reasoning protocol does not declare a safe budget transition reject the request rather than guessing a close sequence.

#### Reasoning effort (`reasoning_effort`)

Chat requests to `/v1/chat/completions` may set `"reasoning_effort": "<level>"` (for example `"low"`, `"medium"`, `"high"`, `"xhigh"`, `"off"`, or `"none"`).

- **Local models:** A non-empty `reasoning_effort` is forwarded verbatim into the chat template's `additionalContext` so each model template validates its own supported values (for example, Qwen4 accepts `"xhigh"`, `"high"`, `"low"`, and `"off"`, defaulting to `"high"`). For reasoning protocols that do not declare a `budgetTransition` (such as Qwen4's tagged `<think>` protocol), omitting `include_reasoning` does not inject `enable_thinking: false`, so `"reasoning_effort": "low"` shortens reasoning while keeping `<think>` open.
- **Remote providers:** When set, `reasoning_effort` is preserved in the forwarded OpenAI-compatible request payload; when omitted, the field is not emitted.

#### Video inputs (`video_url`)

Multipart `messages[].content` parts may include `"type": "video_url"` with a `video_url.url` string, alongside the existing `"image_url"` parts. Local VLM requests map those URLs into vMLX `UserInput` video containers.

#### Reasoning-aware streaming (`include_reasoning`)

Add `"include_reasoning": true` to a streaming `/v1/chat/completions` request to receive reasoning (thinking) tokens as a separate field in each SSE chunk.

**Request** (streaming only):
```json
{
  "model": "mlx-community/Qwen3-9B-4bit",
  "stream": true,
  "include_reasoning": true,
  "messages": [{"role": "user", "content": "Why is the sky blue?"}]
}
```

Each SSE `data:` chunk has the standard OpenAI streaming shape. When `include_reasoning` is `true`, chunks may carry reasoning tokens in `delta.reasoning_content` and/or answer tokens in `delta.content`. The two fields are mutually exclusive within a single chunk — a chunk carries one or the other, not both.

**Streaming chunk with reasoning token:**
```json
{
  "id": "chatcmpl-abc123",
  "object": "chat.completion.chunk",
  "created": 1712000000,
  "model": "mlx-community/Qwen3-9B-4bit",
  "choices": [
    {
      "index": 0,
      "delta": {"role": "assistant", "reasoning_content": "Let me think..."},
      "finish_reason": null
    }
  ]
}
```

**Streaming chunk with answer token:**
```json
{
  "choices": [
    {
      "index": 0,
      "delta": {"content": "Rayleigh scattering"},
      "finish_reason": null
    }
  ]
}
```

The final chunk has `"finish_reason": "stop"` and an empty `delta`. When the backend reports token accounting, the stream then emits one further terminal chunk with an empty `choices` array and a `usage` object, immediately before `data: [DONE]`:

```json
{
  "choices": [],
  "usage": {
    "prompt_tokens": 42,
    "completion_tokens": 64,
    "total_tokens": 106
  }
}
```

`usage` also carries `prompt_tokens_details.cached_tokens` when a carried session reused part of the prompt; `prompt_tokens` is the full rendered prompt (cached + prefilled), and `cached_tokens` is the authoritative reused count. `x_loop_detected: true` appears when the server's n-gram loop detector fired (repeated token window). Both are omitted when they do not apply. Carried reuse covers plain text and tool-bearing turns (assistant tool calls, tool results, and follow-ups reuse the prefix when the transcript extends the recorded history); speculative decoding (MTP is supported; DFlash/DDTree rebuild), thinking budgets, and media turns follow their respective session eligibility rules. `finish_reason` propagates the backend stop reason (`"length"` on `max_tokens`, `"tool_calls"` for tool calls, or `"stop"`). Clients that do not want the extra chunk can ignore any chunk with an empty `choices` array.

Omitting `include_reasoning` or setting it to `false` returns the default OpenAI-compatible stream — reasoning tokens are not surfaced and the output is identical to the standard path.

#### Chat request compatibility & streaming parity

- **`max_completion_tokens`:** On `POST /v1/chat/completions`, `max_completion_tokens` is accepted as a fallback when `max_tokens` is omitted.
- **`"developer"` role:** Messages with `"role": "developer"` are accepted alongside `"system"` (mapped to `.system` for local MLX models and eligible for leading-message preamble caching when no media is attached).
- **Pre-header streaming errors:**
  - `POST /v1/chat/completions` (`stream: true`): `OpenAIChatRequestValidator` rejections return HTTP `400` JSON before SSE headers are written. (Once SSE headers are written, downstream `service.streamChat` / `service.streamNormalizedEvents` errors emit SSE error events on current `main`.)
  - `POST /v1/messages` (`stream: true`) and `POST /v1beta/models/<model>:streamGenerateContent`: `service.streamChat` is opened before SSE headers are written, so pre-stream failures return HTTP JSON error responses (`400` capability errors, `404` model not found, `413` admission limits, `429` queue full with `Retry-After`, `499` client disconnect, `503`, `500`) instead of upgrading to SSE. Gemini error bodies map statuses to `INVALID_ARGUMENT`, `NOT_FOUND`, `RESOURCE_EXHAUSTED`, `UNAVAILABLE`, `CANCELLED`, or `INTERNAL`.
- **Anthropic streaming (`POST /v1/messages`, `stream: true`):** Accumulates multi-chunk `delta.toolCalls` (merged by `index`, falling back to `id`), emits `tool_use` content blocks with `input_json_delta` before closing, maps `finish_reason: "length"` to `stop_reason: "max_tokens"` (tool calls to `"tool_use"`, otherwise `"end_turn"`), and preserves trailing `usage` (`input_tokens` / `output_tokens`) in `message_delta`.
- **Gemini streaming (`POST /v1beta/models/<model>:streamGenerateContent`):** Maps `finishReason: "length"` to `"MAX_TOKENS"` (`"stop"`, `"tool_calls"`, and `nil` to `"STOP"`), and includes `usageMetadata` in the final SSE chunk when token counts are reported.

---

### Providers

| Method | Path | Description |
|---|---|---|
| `GET` | `/providers` | List configured providers |
| `POST` | `/providers` | Add or replace a provider (matched by `name`) |
| `DELETE` | `/providers/<name>` | Remove a provider |
| `GET` | `/providers/health` | Health check all providers |
| `GET` | `/providers/<name>/health` | Health check a specific provider |
| `GET` | `/providers/<name>/models` | List models for a specific provider |

**Provider object:**
```json
{
  "name": "openrouter",
  "baseURL": "https://openrouter.ai/api/v1",
  "apiKey": "sk-...",
  "env": {"OPENROUTER_API_KEY": ""},
  "headers": {"x-opencode-session": "llmserverplus"},
  "toolResultFields": {"subq-savant-1.4-free": "output"},
  "enabled": true
}
```

`apiKey` — inline key. `env` — map of env var names to values; leave value empty to read from the process environment. At least one auth source is required. `toolResultFields` — per-model map from model id to the JSON key that carries a `role: tool` result upstream: `"content"` (default for unlisted models, standard OpenAI-compatible) or `"output"` for Responses-backed gateways whose chat shim expects a `function_call_output` field (OpenCode Go's `subq-savant-1.4-free`). An exact model-id match wins; otherwise the longest configured prefix applies. `headers` — extra HTTP headers sent on every request to this provider (model listing, chat, and health probes). Use it for gateways that require a session or routing header, such as OpenCode Go's `x-opencode-session` or Command Code's `CommandCode-Session-Id`; a `headers` value pins that header statically, overriding the per-conversation resolution described below. Every outbound request identifies itself with `User-Agent: llmserverplus/<version>` unless the `headers` map sets `User-Agent`.

`POST /providers` validates `baseURL` and rejects the request with `400` when it is empty, not a parseable URL with a host, or uses a scheme other than `http`/`https`; the previously stored configuration is left unchanged.

`GET /providers` never returns secrets: `apiKey` is `null` and stored `env` and `headers` values are replaced with empty strings. `POST /providers` returns the saved provider in the same redacted shape. Presence is reported via the `hasInlineAPIKey` and `hasStoredEnvValue` booleans. Upserts treat a `null`/empty `apiKey`, empty `env` values, and an empty `headers` map as "keep the stored value", so editing flows never need to round-trip credentials or custom headers.

**Request body limit:** every endpoint rejects request bodies larger than `maxBodySizeBytes` (default 64 MiB, minimum 1024 bytes; see Settings) with `413 Payload Too Large` and closes the connection. The declared `Content-Length` is checked before the body is read, and streamed/chunked bodies are rejected as soon as cumulative bytes exceed the limit.

**Remote chat capability contract.** Provider-prefixed models (e.g. `openai/gpt-4o`) proxy to the remote provider; every other accepted request control is forwarded unchanged apart from the provider prefix and the required `stream` change. Against Anthropic and Gemini upstreams, controls their APIs cannot express — `repetition_penalty`, `presence_penalty`, `frequency_penalty`, and `logprobs`/`top_logprobs` — are rejected with a structured `400` error naming the parameter instead of being silently dropped. OpenAI-compatible upstreams receive the request losslessly. `session_id` and the draft-speculation controls (`draft_model`, `num_draft_tokens`, `draft_strategy`, `drafter_path`, `block_size`, `branching_budget`) are local-inference controls: OpenAI-compatible upstreams receive them verbatim in the JSON body (they may ignore fields they do not implement), while the Anthropic and Gemini mappers drop them because those APIs cannot express them. `X-Request-Priority` applies to local queueing only; remote requests are dispatched immediately.

**Client identity and conversation sessions.** Every outbound request carries `User-Agent: llmserverplus/<version>` (`llmserverplus/dev` when no bundle version is present); a `User-Agent` entry in the provider's `headers` map overrides it. Chat requests to remote providers also carry `x-opencode-session`. A static value in the provider's `headers` map pins the header for every request. Without one, the value is resolved from the inbound `x-opencode-session` header, then the request body's `session_id`, then a stable conversation key derived from the model, the system messages, and the first user message. The derived key stays the same for every turn of a conversation and changes when that prefix changes, so gateways such as OpenCode Go — which rejects chat requests without the header as `400 MissingSessionID` — stay routable and prompt-cacheable without per-request configuration. The same conversation id is also sent as `CommandCode-Session-Id`, the header Command Code's Provider API requires on `/v1/chat/completions`, `/v1/messages`, and `/v1/responses` from 2026-12-23 00:00 UTC on GOAT, Pro, and Max plans (a request without one fails as `400 session_id_required`). That header carries the conversation id trimmed, when it is non-empty printable ASCII of at most 256 characters; any other value is replaced by the derived key, so it is always accepted and still stable across a conversation. A `CommandCode-Session-Id` entry in the provider's `headers` map pins it; a pinned `x-opencode-session` does not affect it. Model listing and health probes do not need the session header.

**Remote embeddings are not supported:** an embeddings request for a provider-prefixed model returns `400` with an error naming the capability gap (previously an opaque `500`).

**Response** `GET /providers/health`:
```json
{
  "providers": [
    {"name": "openrouter", "reachable": true, "latencyMs": 142.3, "lastError": null}
  ]
}
```

**Response** `GET /providers/<name>/health`:
```json
{"name": "openrouter", "reachable": true, "latencyMs": 142.3, "lastError": null}
```

`reachable` is `true` only when the provider's models endpoint responds with HTTP 2xx. Probes are protocol-aware: providers whose names contain `anthropic`/`claude` are probed with `x-api-key` auth, names containing `gemini`/`google` with a `key` query parameter on `/v1beta/models`, and everything else as OpenAI-compatible Bearer `GET {baseURL}/models` — the same path `OpenAIProvider` uses for listing, with no extra `/v1` inserted. A China coding-plan base such as `https://api.z.ai/api/coding/paas/v4` is therefore probed at `.../v4/models`. `latencyMs` is `null` when the probe did not complete (e.g. timeout or DNS failure). `lastError` is `null` on success and names the failure class otherwise: `"authentication failed (HTTP 401/403)"`, `"models endpoint not found (HTTP 404)"`, `"rate limited (HTTP 429)"`, `"provider server error (HTTP 5xx)"`, or a transport error description.

---

### Settings

| Method | Path | Description |
|---|---|---|
| `GET` | `/settings` | Get current settings |
| `PUT` | `/settings` | Replace all settings |
| `PATCH` | `/settings` | Partial update (omitted fields unchanged) |

`providers` and `mcpServers` are **not** included in the settings object — manage them via their own endpoints.

**Settings object:**
```json
{
  "port": 5801,
  "modelsDirectory": "~/MLXModels",
  "authToken": null,
  "allowedOrigins": [],
  "trustLoopback": true,
  "listenHost": "127.0.0.1",
  "mcpEnabled": true,
  "logLevel": "info",
  "modelIdleTimeoutSeconds": 0,
  "maxCachedModels": 1,
  "maxConcurrentInferenceSlots": 1,
  "maxInferenceQueueDepth": 10,
  "maxPromptTokens": null,
  "maxQueueWaitMs": null,
  "maxPrefixCachesPerModel": 2,
  "maxPrefixKeyTokens": 512,
  "implicitSessionReuseFromUser": true,
  "implicitSessionReuseFromPrefix": false,
  "maxCarriedSessions": 1,
  "enableDiskCache": false,
  "diskCacheDirectory": null,
  "diskCacheMaxGB": 10,
  "kvCachePolicy": "auto",
  "localTopP": null,
  "localKVBits": null,
  "localKVGroupSize": null,
  "localQuantizedKVStart": null,
  "localMaxKVSize": null,
  "localPrefillStepSize": null,
  "localWiredLimitMB": null,
  "localStreamMode": "scoped_new_stream",
  "enablePromptLookup": false,
  "maxBodySizeBytes": 67108864,
  "runtimeProfile": "balanced",
  "speculativeDecodingProfile": "off",
  "speculativeBlockSize": 4,
  "draftModelPaths": {
    "mlx-community/Qwen3-8B-MLX-4bit": "mlx-community/Qwen3-8B-Draft-MLX-4bit"
  },
  "distributedInference": {
    "mode": "off",
    "discoveryEnabled": false,
    "trustMode": "tofu",
    "allowedPeerFingerprints": [],
    "staticPeers": []
  }
}
```

`logLevel` values: `"debug"`, `"info"`, `"warning"`, `"error"`.

`listenHost`: `"127.0.0.1"` (loopback only) or `"0.0.0.0"` (all interfaces). Setting `--expose` at startup sets this to `"0.0.0.0"`.

`mcp_allowed_hosts` (config file only, not in the settings object): optional array of `Host` header patterns accepted by the MCP Streamable-HTTP proxy (`POST /mcp`), used for DNS-rebinding protection. When unset, the effective list is derived from `listenHost` (loopback-bound → `localhost`-only; `0.0.0.0` → any Host). See [Host header validation](#host-header-validation-dns-rebinding-protection) below.

`modelIdleTimeoutSeconds`: Seconds of inactivity before an unused cached MLX model is unloaded from memory (default `600`). Set to `0` to disable idle eviction. Idle eviction runs per model after the last completed request; active generations prevent eviction. Use `POST /models/unload` to force immediate unload of all cached models when the server is idle.

`maxCachedModels`: Maximum number of MLX models kept loaded in memory at once (default `2`). When exceeded, the least-recently-used cached model is evicted before loading a new one.

## Tool-call emission contract (local models)

A tool-call-shaped emission from a local model is **never silently dropped
and never downgraded to plain prose without a signal**:

- Calls the runtime accepts are delivered as structured `tool_calls`
  (OpenAI routes) or `tool_use` blocks (Anthropic route) with
  `finish_reason: "tool_calls"` / `stop_reason: "tool_use"`. This holds even
  when the model names a function you did not declare: the call is surfaced
  and the client applies policy.
- Calls the runtime refuses (malformed framing, incomplete output, missing
  name, invalid arguments, parser budget) are counted, not discarded
  silently. The count is exposed as `usage.x_rejected_tool_calls`
  (streaming: on the final usage chunk) and as `rejectedToolCalls` in
  `GET /v1/log` entries.

Supported dialect detection and recovery live in the model runtime
(`ToolCallFormat`: json, lfm2, xml_function, qwen3_5, glm4, gemma, gemma4,
kimi_k2, minimax_m2, atem, mistral, llama3, gpt_oss). Clients that want tool
execution must still send the request `tools` array; a model that emits tool
syntax during a no-tools request streams it as ordinary content. Tool
parameter schemas are supplied to the runtime's parser and argument normalizer
as native JSON schema dictionaries (separately from Jinja template rendering)
so XML and text-encoded dialects (including `xml_function` on Qwen4 MoE)
coerce declared `integer`, `number`, `boolean`, `array`, and `object`
parameters to native JSON types in `tool_calls[].function.arguments`.

`maxPromptTokens`: Optional admission bound for local chat requests (default `null` = unlimited). When set, a request whose rendered prompt exceeds this many token count is rejected with **413 Payload Too Large** after the chat template is applied but before prefill begins. The error body names both the actual token count and the limit. Applies to the local MLX inference path; proxied remote providers are unaffected.

`maxQueueWaitMs`: Optional queue-wait bound (default `null` = unlimited). When set, a request that has waited longer than this many milliseconds while all inference slots were busy fails with **429 Too Many Requests** instead of starting; requests already running are unaffected.

Example: `"maxPromptTokens": 45000, "maxQueueWaitMs": 1500` bounds a request to roughly 45k tokens and 1.5 s of queueing.

`maxPrefixCachesPerModel`: Maximum number of prefix KV-cache entries retained per model (default `2`, minimum `1`). Older entries are evicted LRU when the limit is exceeded.

`maxPrefixKeyTokens`: Maximum number of conversation history tokens included in the prefix cache key (default `512`). Increasing this value allows longer conversation prefixes to be matched but increases tokenization overhead on each request. Set to `0` to disable token-based prefix matching and fall back to system-prompt-only keys.

`implicitSessionReuseFromUser`: When `true` (default), a request without `session_id` but with the OpenAI-standard `user` field carries its KV prefix across turns under the key `user:<value>`. `user` identifies the client, so this is safe for agent harnesses that send one stable user per agent.

`implicitSessionReuseFromPrefix`: When `true` (default `false`), a request with neither `session_id` nor `user` carries its prefix under a hash of the system prompt, tool names, and leading history tokens. **Collision warning:** clients with identical system prompts and tool sets share one carried session; concurrent agents in that shape will repeatedly diverge-rebuild. Prefer `session_id` or `user`.

`maxCarriedSessions`: Maximum number of carried sessions generating simultaneously (default `1`, minimum `1`). Additional concurrent carried sessions fall back to the stateless batch path for that turn; the limit protects multi-slot batch throughput.

Carried reuse now also covers **tool-bearing turns**: an assistant tool call, its tool results, and follow-up turns reuse the prefix when the transcript extends the recorded history. `usage.prompt_tokens_details.cached_tokens` reports the reused count. Diverged transcripts (edited tool results or rewritten calls) rebuild safely.

`enableDiskCache`: Opt-in SSD tier for prefix KV retention across server restarts (default `false`). When enabled, vMLX's disk cache tier is activated at model load.

`diskCacheDirectory`: Optional directory for cached prefix blocks. Must resolve under the server config directory (`~/.llmserverplus` by default). When unset or `null`, defaults to `~/.llmserverplus/disk-cache`.

`diskCacheMaxGB`: Maximum disk space for the SSD cache tier in gigabytes (default `10`, minimum `0.1`).

`kvCachePolicy`: KV-cache quantization policy. `"auto"` (default) applies 8-bit quantization when system RAM headroom is below 16 GB; `"int8"` always forces 8-bit quantization; `"none"` disables quantization regardless of available RAM.

Advanced local runtime override fields are optional. When unset or `null`, the server keeps the existing auto-tuned behavior.

- `localTopP`: Default local sampling `top_p` value.
- `localKVBits`: Override KV-cache quantization bits.
- `localKVGroupSize`: Override KV-cache quantization group size.
- `localQuantizedKVStart`: Override the token index where quantized KV storage begins.
- `localMaxKVSize`: Override the maximum KV-cache size.
- `localPrefillStepSize`: Override the prefill chunk size used for long prompts.
- `localWiredLimitMB`: Set the macOS wired memory limit in MB for local model serving. On macOS 26+, this uses the MLX `WiredMemoryManager` API to reserve wired memory at startup, eliminating the need for manual `sysctl` configuration. When unset or `null`, the server uses the default system wired memory limit.
- `localStreamMode`: Local MLX stream mode. Values are `"scoped_new_stream"`, `"reused_task_local_stream"`, or `"thread_default_stream"`. The default is `"scoped_new_stream"`; alternate modes are exposed for benchmarking and diagnostics and do not change the production execution path until validated.
- `enablePromptLookup`: Opt-in model-free prompt lookup speculative decoding (`PromptLookupConfiguration`, default `false`). Enabled only when explicitly set to `true`.
- `maxBodySizeBytes`: Maximum accepted HTTP request body size in bytes. Default 67108864 (64 MiB); values below 1024 are clamped to 1024. Oversized requests receive `413 Payload Too Large`.
- `runtimeProfile`: Local runtime profile. Values are `"fast"`, `"balanced"`, `"long_context"`, or `"agent"`. The default is `"balanced"`. Profile defaults are applied before the advanced local runtime override fields above, so explicit numeric overrides still win. For a documented agent workload preset (Qwen 3.8 MTP, prefix cache, wired limit), see `docs/agent-serving.md` and `config/agent-serving.example.json`.
- `speculativeDecodingProfile`: Local speculative decoding profile. Values are `"off"`, `"auto"`, `"mtp"`, `"dflash"`, and `"ddtree"`; the safe default is `"off"`. `"auto"` prefers in-checkpoint MTP when the target declares and retains MTP heads, then a discovered MTP sidecar (`{stem}-MTP-bf16` before `{stem}-MTP-{target-quant}`), otherwise a validated DFlash/draft-model naming pair. Configured `draftModelPaths` still win.
- `speculativeBlockSize`: Default speculative draft width for local MTP/DFlash/DDTree (integer `1`–`8`, default `4`). Request `block_size` overrides this per call. Values outside the range are clamped.
- `draftModelPaths`: Map of target model IDs to drafter paths. Relative paths are resolved below `modelsDirectory`; absolute paths must also remain below that directory. Configured mappings take precedence over discovered naming pairs.
- `distributedInference`: Distributed inference configuration surface. **Evaluation-only:** these fields round-trip on `GET/PUT/PATCH /settings` and appear in diagnostics, but they do not enable multi-node execution. `GET /v1/diagnostics/distributed` always reports `executionReady: false`.

`distributedInference` fields:

- `mode`: `"off"`, `"auto"`, `"replica"`, `"pipelined"`, or `"wired"`.
- `discoveryEnabled`: Enable peer discovery for evaluation and diagnostics.
- `trustMode`: `"tofu"`, `"allowlist"`, or `"denyAll"`.
- `allowedPeerFingerprints`: Explicit allowlist used when `trustMode` is `allowlist`.
- `staticPeers`: Manually configured peers as `{ "host": string, "port": int }` entries.

These fields affect local MLX inference only. They do not affect remote provider requests.

---

### MCP

| Method | Path | Description |
|---|---|---|
| `GET` | `/mcp/health` | MCP subsystem liveness |
| `GET` | `/mcp/status` | Connection status for all MCP servers |
| `GET` | `/mcp/tools` | All tools across all connected MCP servers |
| `GET` | `/mcp/tools/search` | Ranked MCP tool discovery query |
| `POST` | `/mcp/call` | Call an MCP tool |
| `POST` | `/mcp` | Supported MCP hub transport for remote clients |
| `GET` | `/mcp` | Optional Streamable HTTP SSE stream; returns `405 Method Not Allowed` (JSON-only hub) |
| `DELETE` | `/mcp` | Optional Streamable HTTP session termination; returns `405 Method Not Allowed` |
| `GET` | `/mcp/servers` | List configured MCP servers |
| `POST` | `/mcp/servers` | Add or replace an MCP server (matched by `name`) |
| `DELETE` | `/mcp/servers/<name>` | Remove an MCP server |
| `GET` | `/mcp/servers/<name>/health` | Cached connection status and tool count (no tool schemas) |

**Response** `GET /mcp/health`:
```json
{"status":"ok"}
```

#### MCP hub transport (MVP)

`llmserverplus` exposes a small MCP hub surface for remote clients over plain HTTP.

- Supported public transport: `POST /mcp`
- Supported JSON-RPC methods through the hub: `initialize`, `tools/list`, `tools/call`
- Current transport mode is stateless request/response JSON
- `MCP-Session-Id` is not required and is not used for hub state in MVP
- `GET /mcp` and `DELETE /mcp` are not supported in MVP and return `405 Method Not Allowed` with `Allow: POST`. Streamable HTTP clients treat `405` as “SSE/session teardown not offered” and continue with POST; a `404` is treated as a dead endpoint and breaks tool discovery.
- `/mcp/tools` and `/mcp/call` remain useful admin and diagnostic shortcuts, but they are not the MCP transport contract for remote clients
- `tools/call` now preserves rich MCP results, including `structuredContent`, top-level `_meta`, and mixed content payloads such as text, image, audio, and embedded resources
- Both stdio-backed and streamable HTTP MCP servers can be reached through the hub surface

These endpoints use the same server-wide bearer-token auth as the rest of the HTTP API. When `authToken` is configured, remote MCP clients must send:

```http
Authorization: Bearer <token>
```

For `POST /mcp`, send:

```http
Content-Type: application/json
Accept: application/json
```

##### Host header validation (DNS-rebinding protection)

The MCP Streamable-HTTP transport validates the request `Host` header to prevent DNS-rebinding attacks. The accepted `Host` patterns are controlled by the `mcp_allowed_hosts` config field:

- **Unset (default):** derived from `listenHost`. A loopback-bound server (`127.0.0.1`) accepts only `localhost`/`127.0.0.1`/`[::1]` Hosts; a server bound to `0.0.0.0` (started with `--expose`) accepts any `Host`. This matches the HTTP server's own exposed posture, so remote clients (e.g. an agent connecting over a tailnet) work without extra configuration.
- **Set to an explicit list:** each entry is a host pattern in the swift-sdk's format — `host:port` for an exact port, or `host:*` for any port. Example: `["198.51.100.10:*", "127.0.0.1:*"]`.
- **Sentinel `["*"]`:** disables Host validation entirely (equivalent to the HTTP layer being exposed). Use only when the server is intentionally reachable from untrusted networks and the Host header is not a meaningful trust signal.

A request whose `Host` header does not match is rejected with `421 Misdirected Request` and a JSON-RPC error body (`"Misdirected Request: Host header not allowed"`).

**Request** `POST /mcp` initialize:
```json
{
  "jsonrpc": "2.0",
  "id": "1",
  "method": "initialize",
  "params": {
    "protocolVersion": "2025-11-25",
    "capabilities": {},
    "clientInfo": {"name": "remote-client", "version": "1.0"}
  }
}
```

**Request** `POST /mcp` tools/list:
```json
{
  "jsonrpc": "2.0",
  "id": "2",
  "method": "tools/list",
  "params": {}
}
```

**Request** `POST /mcp` tools/call:
```json
{
  "jsonrpc": "2.0",
  "id": "3",
  "method": "tools/call",
  "params": {
    "name": "playwright_click",
    "arguments": {"selector": "#submit"}
  }
}
```

**Known MVP limitations**

- No SSE session channel for server-initiated messages
- No stateful MCP session lifecycle over HTTP
- Successful hub responses still follow the current stateless transport behavior; fields such as `result.isError` may be omitted when false
- Slow tool calls are bounded by each server's `toolCallTimeoutSeconds`; when the timeout is hit, the hub returns a `tools/call` result with `isError: true`

**MCP server config object:**
```json
{
  "id": "550e8400-e29b-41d4-a716-446655440000",
  "name": "playwright",
  "enabled": true,
  "transport": "streamable_http",
  "url": "http://localhost:8931/mcp",
  "headers": {"Authorization": "Bearer token"},
  "command": null,
  "arguments": [],
  "environment": {},
  "autoConnect": true,
  "toolPrefix": "playwright",
  "toolCallTimeoutSeconds": 45
}
```

`transport`: `"stdio"` or `"streamable_http"`.

For stdio servers, `command` is the executable path and `arguments` are passed to it. `environment` is merged into the child process environment. If `command` points inside a macOS `.app` bundle, the host prelaunches that app bundle before spawning the stdio MCP binary. Servers that do not complete the MCP initialisation handshake within 10 seconds are marked as timed out with an error.

For HTTP servers, `url` is the MCP endpoint and `headers` are sent with every request.

`toolPrefix` namespaces all tool names from this server (e.g. prefix `playwright` → tool `click` becomes `playwright_click`). Defaults to a sanitised form of `name`.

For MVP, aggregated tool identity is the prefixed tool name. As long as a server keeps the same configured `toolPrefix` and the upstream tool keeps the same original name, the hub exposes the same public tool name across reconnects and refreshes.

**Response** `GET /mcp/status`:
```json
{
  "servers": [
    {
      "id": "550e8400-...",
      "name": "playwright",
      "connected": true,
      "toolCount": 12,
      "lastError": null,
      "tools": null
    }
  ]
}
```

**Response** `GET /mcp/tools`:
```json
{
  "servers": [...],
  "tools": [
    {
      "name": "playwright_click",
      "title": "Click Element",
      "description": "Click an element",
      "inputSchema": {"type": "object", "properties": {...}},
      "outputSchema": {"type": "object"},
      "annotations": {"readOnlyHint": false, "idempotentHint": true},
      "icons": [{"src": "https://example.com/icon.png", "mimeType": "image/png"}],
      "_meta": {"vendor.example/source": "remote"}
    }
  ]
}
```

**Request** `GET /mcp/tools/search?q=reminders&limit=5&server=imcp`:

- `q` is required and must be non-empty
- `limit` is optional; defaults to `10` and is clamped to `1...50`
- `server` is optional; when present, results are limited to that server namespace/name

**Response** `GET /mcp/tools/search`:
```json
{
  "query": "reminders",
  "results": [
    {
      "tool": {
        "name": "imcp_search_reminders",
        "title": "Search Reminders",
        "description": "Find reminder items",
        "inputSchema": {"type": "object"},
        "annotations": {"readOnlyHint": true}
      },
      "serverName": "imcp",
      "score": 42
    }
  ]
}
```

The current scorer is lexical and metadata-based. It boosts exact tool-name matches, tool prefix/server-name matches, and token overlap in `name`, `title`, and `description`. It is intended to reduce prompt bloat by returning a small relevant subset, while leaving `GET /mcp/tools` available for full diagnostics.

**Response** `GET /mcp/servers/<name>/health`:

Returns an `MCPServerSummary` from cached in-memory state. Does **not** connect to the server or refresh tool schemas; use `GET /mcp/tools` or `POST /mcp` (`tools/list`) for full tool discovery.

```json
{
  "id": "550e8400-...",
  "name": "playwright",
  "connected": true,
  "toolCount": 12,
  "lastError": null
}
```

`lastError` is set when the last connection attempt or tool refresh failed (e.g. missing env vars, binary not found, upstream `tools/list` failure, or connection timeout).

`toolCount` reflects the current live registry for that server when connected. If a server is disabled, removed from config, or reconnects with a smaller tool set, stale tools are removed from aggregate listings.

The menu bar MCP Settings chevron uses `GET /mcp/tools` for names and descriptions. Later `GET /mcp/servers/<name>/health` polls must not replace that catalog with a count-only snapshot; the UI keeps the previous tool list while `toolCount` is unchanged.

**Full tool schemas** (admin/diagnostic):

```json
{
  "id": "550e8400-...",
  "name": "playwright",
  "connected": true,
  "toolCount": 12,
  "lastError": null,
  "tools": [
    {
      "name": "playwright_click",
      "title": "Click Element",
      "description": "Click an element",
      "inputSchema": {"type": "object"},
      "annotations": {"readOnlyHint": false}
    }
  ]
}
```

Use `GET /mcp/tools` (aggregate) or per-server tool listing endpoints for responses that include the `tools` array.

**Request** `POST /mcp/call`:
```json
{"name": "playwright_click", "arguments": {"selector": "#submit"}}
```

**Response** `POST /mcp/call`:
```json
{
  "content": [{"type": "text", "text": "Clicked element"}],
  "structuredContent": {"ok": true},
  "isError": false,
  "_meta": {"vendor.example/executionTimeMs": 42}
}
```

The MCP hub transport at `POST /mcp` preserves the same rich tool result fields. For example, a successful `tools/call` result may include:

```json
{
  "jsonrpc": "2.0",
  "id": "3",
  "result": {
    "content": [
      {"type": "text", "text": "rich: hello"},
      {
        "type": "resource",
        "resource": {
          "uri": "file:///tmp/rich.txt",
          "mimeType": "text/plain",
          "text": "resource body"
        }
      }
    ],
    "structuredContent": {"ok": true, "echoed": "hello"},
    "_meta": {"executionTimeMs": 42, "source": "stdio-fixture"}
  }
}
```

For unknown tools, unavailable servers, invalid params, or timed-out tool calls, the hub currently returns a successful JSON-RPC envelope with a `tools/call` result containing `isError: true` and a human-readable text message in `content`.

Tool descriptors now preserve richer MCP metadata when the upstream server provides it, including `title`, `annotations`, `icons`, `outputSchema`, and `_meta`.

---

### Management

| Method | Path | Description |
|---|---|---|
| `POST` | `/shutdown` | Gracefully shut down the server |
| `POST` | `/reload` | Reload config (equivalent to SIGHUP) |
| `GET` | `/log?limit=<1…500>&cursor=<entry-id>` | Request log (newest first; default page size 100) |
| `DELETE` | `/log` | Clear the request log |
| `GET` | `/log/inference?limit=<1…500>&cursor=<entry-id>` | Inference-only log (newest first; default page size 100) |
| `DELETE` | `/log/inference` | Clear the inference log |

**Response** `POST /shutdown`:
```json
{"status":"shutting_down"}
```

**Response** `POST /reload`:
```json
{"status":"reloaded"}
```

`POST /reload` loads the configuration from disk (preserving `LLM_MODELS_DIR`
when set) and applies it live without writing anything back — the in-memory
snapshot is never persisted over the file. If the file is missing or malformed
the server responds `500` with an `error` body and keeps serving with the
current configuration.

**Process signals (`llmserverplus serve`):**

- `SIGHUP`: Retained for the lifetime of `runServe`; calls
  `server.reloadFromDisk()` (preserving `LLM_MODELS_DIR` when set) with full
  parity with `POST /reload`.
- `SIGTERM` / `SIGINT`: Stop signal handling cleanly and shut down the server
  gracefully via `server.stop()`.

**MCP proxy contract:** the `/mcp` endpoint is POST-only stateless
Streamable-HTTP. One retained SDK server/transport serves all proxy requests
for the lifetime of an MCP configuration; SSE/GET negotiation is rejected by
the transport (405/406). Management GET responses (`/mcp/servers`,
`/settings`) never disclose secrets: MCP header and environment values are
redacted to empty strings (keys retained), and the settings `authToken` is
omitted with a `has_auth_token` presence flag. Upserts treat empty
header/environment values as "keep stored", and an omitted settings
`authToken` as "keep" / explicit `""` as "clear". The persisted
`~/.llmserverplus/config.json` (which stores provider keys and tokens) is
written with owner-only `0600` permissions. Management clients (UI, CLI) send
`Authorization: Bearer <authToken>` whenever a token is configured, so
`trustLoopback: false` remains usable remotely.

**Response** `GET /log`:
```json
{
  "nextCursor": "uuid-of-last-entry-or-null",
  "entries": [
    {
      "id": "uuid",
      "timestamp": "2026-03-31T22:00:00Z",
      "method": "POST",
      "path": "/v1/chat/completions",
      "statusCode": 200,
      "durationMs": 1842.5,
      "model": "mlx-community/Qwen3-9B-4bit",
      "promptTokens": 128,
      "completionTokens": 64,
      "tokensPerSecond": 34.7,
      "finishReason": "stop"
    }
  ]
}
```

Inference fields (`model`, `promptTokens`, `completionTokens`, `tokensPerSecond`, `finishReason`) are `null` for non-inference requests. Health, log, and MCP status requests are not logged. Log pages are newest-first. Pass the prior response's `nextCursor` as `cursor` to retrieve the next older page; a `null` cursor means there are no older entries. `limit` defaults to 100 and requests outside 1…500 return `400`.

`/log` is intended for recent mixed operational traffic.

**Response** `GET /log/inference`:
```json
{
  "entries": [
    {
      "id": "uuid",
      "timestamp": "2026-03-31T22:00:00Z",
      "method": "POST",
      "path": "/chat/completions",
      "statusCode": 200,
      "durationMs": 1842.5,
      "model": "mlx-community/Qwen3-9B-4bit",
      "promptTokens": 128,
      "completionTokens": 64,
      "tokensPerSecond": 34.7,
      "finishReason": "stop"
    }
  ]
}
```

`/log/inference` excludes non-inference traffic and is backed by a separate persisted archive so operational traffic does not evict historical inference records from Insights.

**Response** `DELETE /log`:
```json
{"cleared": true}
```

**Response** `DELETE /log/inference`:
```json
{"cleared": true}
```
