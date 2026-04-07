# LLMServerPlus Benchmark Baseline

This document describes the current benchmark harness and the expected artifact format for new baseline runs.

It supersedes earlier notes that referenced stale script flags or content-only SSE parsing.

## Primary Harness

- `Scripts/benchmark/benchmark_models.py`
- `Scripts/benchmark/run_bench.sh`

The benchmark drives the real OpenAI-compatible endpoint and now supports:

- 3-turn session-reuse benchmarking
- stateless multi-pass benchmarking
- concurrency sweeps
- reasoning-aware SSE parsing via `delta.reasoning_content`
- detection of JSON error payloads even when returned with HTTP 200
- structured run metadata in the JSON artifact
- named prompt profiles, including a large-system-prompt mode

## Output Artifacts

Each run writes:

- `<prefix>.results.json`
- `<prefix>.results.csv`

The JSON artifact includes:

- run metadata
- per-turn results
- per-model summaries

Recommended artifact prefix pattern:

- `results/<date>-<scenario>-<build>-<mode>`

Example:

- `results/2026-04-07-baseline-xcode-session`

## Standard Benchmark Scenarios

### Session-reuse baseline

Use this to measure multi-turn cache reuse within a single conversation.

```bash
Scripts/benchmark/run_bench.sh
```

Defaults:

- `PROMPT_PROFILE=default`
- `CONCURRENCY=1`
- `PASSES=1`
- `INCLUDE_REASONING=1`

### Large-system-prompt baseline

Use this to stress prompt prefill and cache reuse under a backend-style system prompt.

```bash
PROMPT_PROFILE=large-system \
OUT_PREFIX="$PWD/results/llmserverplus-large-system-baseline" \
Scripts/benchmark/run_bench.sh
```

### Stateless two-pass prefix-cache check

Use this to test stateless prompt-prefix reuse across independent requests.

```bash
STATELESS=1 \
PASSES=2 \
OUT_PREFIX="$PWD/results/llmserverplus-stateless-prefix" \
Scripts/benchmark/run_bench.sh
```

## Notes On Interpretation

- `ttft_ms` is the first emitted token of either `content` or `reasoning_content`.
- `content_ttft_ms` is the first emitted answer token.
- `reasoning_ttft_ms` is the first emitted reasoning token.
- A turn is considered failed if the stream returns a structured error payload or produces no tokens.
- Reasoning models should now be measurable without silently appearing to emit zero output.
- Non-streaming JSON error bodies such as `unsupportedModelType(...)` are treated as failures, not successes.

## Build Recommendation

For live MLX inference, use the Xcode build path described in `README.md`.

`swift build` is still the correct build for normal development and tests, but the benchmark baseline should be collected against the actual live-inference build you intend to compare in later optimization work.

## Current Baseline

**Date:** 2026-04-07  
**Git commit:** `53dc2acd9ca40335993d367f73d110c8db6f9b1e`  
**Hardware:** Apple M4 Pro, 64 GB unified memory  
**Server config:** port 5801, models dir `/Volumes/EnvoyUltra/models`, `maxConcurrentInferenceSlots=3`, `maxCachedModels=2`, `modelIdleTimeoutSeconds=600`

### Session-reuse baseline (`prompt_profile=default`)

Artifact prefix:

- `results/2026-04-07-baseline-session-c1`

Models:

- `mlx-community/Qwen3.5-9B-MLX-4bit`
- `lmstudio-community/GLM-4.7-Flash-MLX-6bit`
- `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit`

Per-model summary:

| Model | Mean TTFT | Mean Total | Notes |
|---|---:|---:|---|
| `mlx-community/Qwen3.5-9B-MLX-4bit` | 4,084 ms | 14,949 ms | Hybrid-cache model; prefix-cache delta `hits=6 misses=3` across the run |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,737 ms | 18,528 ms | Pure transformer baseline |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 5,100 ms | 6,031 ms | Reasoning stream now measured correctly |

Reasoning-model observation:

- `Phi-4-mini-reasoning-MLX-4bit` now records both answer and reasoning timing.
- Turn 1: `content_ttft_ms=5133`, `reasoning_ttft_ms=7085`
- Turn 2: `content_ttft_ms=5067`, `reasoning_ttft_ms=5542`
- Turn 3: `content_ttft_ms=5099`, `reasoning_ttft_ms=5467`
- Most emitted characters are reasoning characters, which the old harness failed to count.

### Large-system-prompt baseline (`prompt_profile=large-system`)

Artifact prefix:

- `results/2026-04-07-baseline-large-system-c1`

Models:

- `mlx-community/Qwen3.5-9B-MLX-4bit`
- `lmstudio-community/GLM-4.7-Flash-MLX-6bit`

Per-model summary:

| Model | Mean TTFT | Mean Total | Notes |
|---|---:|---:|---|
| `mlx-community/Qwen3.5-9B-MLX-4bit` | 4,644 ms | 17,271 ms | Larger prompt materially increases prefill cost |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,656 ms | 17,180 ms | Similar total latency, lower warm TTFT than Qwen |

Large-prompt observation:

- Qwen3.5-9B turn TTFTs were `5175 ms`, `5158 ms`, and `3599 ms`.
- GLM turn TTFTs were `5130 ms`, `1450 ms`, and `1387 ms`.
- Prefix-cache delta for the large-system run was `hits=4 misses=2`.

### Baseline Takeaways

- The revised harness is now suitable for evaluating future optimization work in `PLAN.md`.
- Reasoning-aware models are no longer invisible to the benchmark.
- The repo now has both a normal session baseline and a large-system-prompt baseline, which is the more relevant case for Osaurus-style cache and prefill optimization claims.

## Post-MetalGate Recheck

**Date:** 2026-04-07  
**Runtime changes:** upstream `mlx-swift` moved to `main`, inference backend now serializes generation, prefix warmup, and teardown through `MetalGate`  
**Important note:** the benchmark metadata still reports commit `53dc2acd9ca40335993d367f73d110c8db6f9b1e` because the benchmark ran from a dirty worktree before committing the runtime changes.

Artifacts:

- `results/2026-04-07-post-metalgate-session-isolated-c1`
- `results/2026-04-07-post-metalgate-large-system-isolated-c1`

These reruns were collected sequentially on an isolated benchmark server config to avoid cross-benchmark contention.

### Session-reuse comparison (`prompt_profile=default`)

| Model | Baseline TTFT | New TTFT | Delta | Baseline Total | New Total | Delta |
|---|---:|---:|---:|---:|---:|---:|
| `mlx-community/Qwen3.5-9B-MLX-4bit` | 4,084 ms | 3,357 ms | -727 ms (-17.8%) | 14,949 ms | 13,854 ms | -1,095 ms (-7.3%) |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,737 ms | 2,613 ms | -124 ms (-4.5%) | 18,528 ms | 17,006 ms | -1,522 ms (-8.2%) |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 5,100 ms | 5,101 ms | +1 ms (+0.0%) | 6,031 ms | 5,561 ms | -470 ms (-7.8%) |

Session-reuse takeaway:

- Qwen improved materially in both TTFT and total latency.
- GLM improved modestly in TTFT and clearly in total latency.
- Phi reasoning latency was effectively unchanged for TTFT, but total latency improved.
- Prefix-cache delta remained `hits=6 misses=3`, matching the baseline hit pattern.

### Large-system comparison (`prompt_profile=large-system`)

| Model | Baseline TTFT | New TTFT | Delta | Baseline Total | New Total | Delta |
|---|---:|---:|---:|---:|---:|---:|
| `mlx-community/Qwen3.5-9B-MLX-4bit` | 4,644 ms | 4,543 ms | -101 ms (-2.2%) | 17,271 ms | 16,506 ms | -765 ms (-4.4%) |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,656 ms | 2,648 ms | -8 ms (-0.3%) | 17,180 ms | 16,341 ms | -838 ms (-4.9%) |

Large-system takeaway:

- Large-prompt TTFT was flat to slightly better.
- Large-prompt total latency improved for both tested models.
- Prefix-cache delta remained `hits=4 misses=2`, again matching baseline behavior.

### Stateless two-pass follow-up (`prompt_profile=default`, `STATELESS=1`, `PASSES=2`)

Artifact prefix:

- `results/2026-04-07-post-metalgate-stateless-prefix-c1`

Observed pass summaries:

- Pass 1
  - `mlx-community/Qwen3.5-9B-MLX-4bit`: mean TTFT `3854 ms`, mean total `13839 ms`
  - `lmstudio-community/GLM-4.7-Flash-MLX-6bit`: mean TTFT `2822 ms`, mean total `16819 ms`
- Pass 2
  - `mlx-community/Qwen3.5-9B-MLX-4bit`: mean TTFT `3420 ms`, mean total `13658 ms`
  - `lmstudio-community/GLM-4.7-Flash-MLX-6bit`: mean TTFT `1480 ms`, mean total `14467 ms`

Stateless takeaway:

- The second pass was faster, especially for GLM, but `/v1/diagnostics/cache` still reported `hits=0 misses=12 warmups=0` across the run.
- So the current post-MetalGate gains are validated for live/session-reuse workloads, not yet for the stateless prefix-cache path.
- This should be treated as a follow-up investigation rather than evidence of a completed stateless prefix-cache win.
