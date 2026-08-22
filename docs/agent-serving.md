# Agent Serving Guide

This guide documents a reproducible **agent serving** configuration for LLMServerPlus.
It composes existing server knobs — no separate engine build is required.

Use this when clients (Claude Code, Cursor, OpenClaw, custom agents) send long system
prompts, reuse sessions across many tool turns, and benefit from prefix retention and
optional speculative decoding.

## Quick Start

1. Copy the example config and adjust paths:

```bash
mkdir -p ~/.llmserverplus
cp config/agent-serving.example.json ~/.llmserverplus/config.json
```

2. Set `modelsDirectory` to your local MLX model root (for example
   `/Volumes/EnvoyUltra/models`).

3. For Qwen 3.8-27B, ensure both models are on disk:

- Target: `mlx-community/Qwen3.8-27B-4bit`
- MTP sidecar: `mlx-community/Qwen3.8-27B-MTP-4bit` (or `{stem}-MTP-bf16` when that directory is present; auto-discovery prefers BF16)

4. Start the server (Xcode release build recommended for live MLX):

```bash
Scripts/xcode-mlx.sh run --release serve \
  --port 5801 \
  --models-dir /Volumes/EnvoyUltra/models \
  --wired-limit 32768
```

5. Point your client at `http://127.0.0.1:5801/v1` (or your Tailscale host when
   using `--expose`).

## Preset Knobs

The example config (`config/agent-serving.example.json`) sets:

| Field | Value | Why |
| --- | --- | --- |
| `runtimeProfile` | `agent` | int8 KV, 8192 max KV, 1024 prefill step |
| `speculativeDecodingProfile` | `mtp` | Use MTP sidecar when available (Qwen 3.8) |
| `localWiredLimitMB` | `32768` | Reserve wired memory for large agent workloads |
| `maxConcurrentInferenceSlots` | `1` | Predictable latency for single-agent sessions |
| `maxPrefixCachesPerModel` | `2` | Retain hot prefix entries per model |
| `maxPrefixKeyTokens` | `512` | Prefix key includes recent history (0 = system-only) |
| `enableDiskCache` | `false` | Off by default; see disk cache section |

`draftModelPaths` maps the Qwen 3.8 target to its MTP sidecar under the models
directory. Leave the map empty to let discovery choose a sidecar: a
`{stem}-MTP-bf16` directory is preferred over `{stem}-MTP-4bit` because the
smaller BF16 head avoids 4-bit dequant overhead. An explicit mapping always
wins.

## Qwen 3.8 MTP Sidecar

MTP drafting uses the official split MLX pair:

```bash
# Autoregressive baseline
Scripts/benchmark/run_bench.sh --model mlx-community/Qwen3.8-27B-4bit

# MTP (requires sidecar on disk)
Scripts/benchmark/run_bench.sh --model mlx-community/Qwen3.8-27B-4bit \
  --draft-strategy mtp --draft-model mlx-community/Qwen3.8-27B-MTP-4bit
```

See `docs/benchmark-matrix.md` (2026-08-17-mtp) for measured TTFT gains.

## When To Enable Disk Cache (Phase 14)

Enable SSD tiered cache when agents restart frequently and you want prefix retention
across process restarts:

```json
{
  "enableDiskCache": true,
  "diskCacheDirectory": null,
  "diskCacheMaxGB": 10
}
```

- `diskCacheDirectory: null` defaults to `~/.llmserverplus/disk-cache`
- Paths must stay under the config directory (see `API.md`)
- Inspect `GET /v1/diagnostics/cache` for `sessionCacheHits` / `sessionCacheMisses`
  (disk tier counters when vMLX reports them)
- Trade-offs: SSD wear, disk space, cached prompt content on disk

Restart persistence benchmark: `Scripts/benchmark/run_disk_cache_restart_bench.sh`

## Client Connection Examples

### curl (session reuse)

```bash
curl http://127.0.0.1:5801/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "mlx-community/Qwen3.8-27B-4bit",
    "session_id": "agent-session-1",
    "messages": [
      {"role": "system", "content": "You are a coding agent..."},
      {"role": "user", "content": "Summarize the repo."}
    ]
  }'
```

Reuse the same `session_id` on follow-up turns so session cache instrumentation
can record hits.

### Claude Code / Cursor

Set the OpenAI-compatible base URL to your server (`http://127.0.0.1:5801/v1` or
Tailscale). Use the full model id from `GET /v1/models`. Generated editor profiles
are deferred to Phase 3.

## Benchmarking The Agent Preset

Isolated test instance (port 5802):

```bash
LLMSERVERPLUS_CONFIG_DIR=/tmp/llmtest-agent \
  Scripts/xcode-mlx.sh run --release serve --port 5802 \
  --models-dir /Volumes/EnvoyUltra/models --wired-limit 32768 &

BENCHMARK_PRESET=agent \
LLMSP_BASE=http://127.0.0.1:5802 \
OUT_PREFIX=./results/2026-08-18-agent-preset \
Scripts/benchmark/run_bench.sh

curl -X POST http://127.0.0.1:5802/v1/shutdown
```

`BENCHMARK_PRESET=agent` selects Qwen 3.8 with MTP, `large-system` prompt profile,
and 3-turn session reuse. Override with `MODELS` as needed.

## Diagnostics

- `GET /v1/diagnostics/cache` — prefix and session/disk cache counters
- `GET /v1/diagnostics/runtime` — active profile, queue, speculative state
- `GET /v1/queue/status` — queue depth and slot usage

## Related Docs

- `API.md` — settings fields and diagnostics
- `docs/benchmark-matrix.md` — recorded benchmark rows
- `NEW-BASELINE.md` — harness scenarios and artifact format
- `PLAN.md` Phase 15 — acceptance criteria for this preset
