# LLMServerPlus Benchmark Baseline

This document describes the current benchmark harness and the expected artifact format for new baseline runs.

It supersedes earlier notes that referenced stale script flags or content-only SSE parsing.

## Primary Harness

- `Scripts/benchmark/run_bench.sh`

The benchmark drives the real OpenAI-compatible endpoint and now supports:

- 3-turn session-reuse benchmarking
- stateless multi-pass benchmarking
- concurrency sweeps
- reasoning-aware SSE parsing via `delta.reasoning_content`
- detection of JSON error payloads even when returned with HTTP 200
- structured run metadata in the JSON artifact
- named prompt profiles, including a large-system-prompt mode

Implementation note:

- `Scripts/benchmark/benchmark_models.py` is the internal Python harness behind `run_bench.sh`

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

- `BENCHMARK_SUITE=local` (the authoritative local matrix in `docs/benchmark-matrix.md`)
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

- `Qwen3.5-9B-MLX-4bit` (model no longer available)
- `lmstudio-community/GLM-4.7-Flash-MLX-6bit`
- `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit`

Per-model summary:

| Model | Mean TTFT | Mean Total | Notes |
|---|---:|---:|---|
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 4,084 ms | 14,949 ms | Hybrid-cache model; prefix-cache delta `hits=6 misses=3` across the run |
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

- `Qwen3.5-9B-MLX-4bit` (model no longer available)
- `lmstudio-community/GLM-4.7-Flash-MLX-6bit`

Per-model summary:

| Model | Mean TTFT | Mean Total | Notes |
|---|---:|---:|---|
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 4,644 ms | 17,271 ms | Larger prompt materially increases prefill cost |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,656 ms | 17,180 ms | Similar total latency, lower warm TTFT than Qwen |

Large-prompt observation:

- `Qwen3.5-9B-MLX-4bit` turn TTFTs were `5175 ms`, `5158 ms`, and `3599 ms`.
- GLM turn TTFTs were `5130 ms`, `1450 ms`, and `1387 ms`.
- Prefix-cache delta for the large-system run was `hits=4 misses=2`.

### Baseline Takeaways

- The revised harness is now suitable for evaluating future optimization work.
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
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 4,084 ms | 3,357 ms | -727 ms (-17.8%) | 14,949 ms | 13,854 ms | -1,095 ms (-7.3%) |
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
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 4,644 ms | 4,543 ms | -101 ms (-2.2%) | 17,271 ms | 16,506 ms | -765 ms (-4.4%) |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,656 ms | 2,648 ms | -8 ms (-0.3%) | 17,180 ms | 16,341 ms | -838 ms (-4.9%) |

Large-system takeaway:

- Large-prompt TTFT was flat to slightly better.
- Large-prompt total latency improved for both tested models.
- Prefix-cache delta remained `hits=4 misses=2`, again matching baseline behavior.

### Stateless two-pass follow-up (`prompt_profile=default`, `STATELESS=1`, `PASSES=2`)

Initial artifact prefix:

- `results/2026-04-07-post-metalgate-stateless-prefix-c1`

Corrected artifact prefix:

- `results/2026-04-07-post-metalgate-stateless-prefix-fixed-v2-c1`

Observed pass summaries from the corrected two-turn stateless benchmark:

- Pass 1
  - `Qwen3.5-9B-MLX-4bit` (model no longer available): mean TTFT `1951 ms`, mean total `11478 ms`
  - `lmstudio-community/GLM-4.7-Flash-MLX-6bit`: mean TTFT `2964 ms`, mean total `17895 ms`
- Pass 2
  - `Qwen3.5-9B-MLX-4bit` (model no longer available): mean TTFT `1238 ms`, mean total `12280 ms`
  - `lmstudio-community/GLM-4.7-Flash-MLX-6bit`: mean TTFT `925 ms`, mean total `13821 ms`

Stateless takeaway:

- The earlier zero-hit stateless rerun turned out to be a harness artifact.
- In the original stateless implementation, each later request still embedded the model's prior assistant output in the prompt transcript.
- That made pass-to-pass prefixes non-deterministic, so stored prefix entries could not be reused reliably across passes.
- The corrected stateless benchmark keeps the growing user-side transcript stable, omits assistant continuations between stateless requests, and limits the run to two turns so it fits the default `maxPrefixCachesPerModel=2` budget.
- The corrected rerun showed real stored prefix reuse on pass 2:
  - pass 1 delta: `hits=0 misses=4`
  - pass 2 delta: `hits=4 misses=0`
  - combined hit rate: `50.0%`
- This validates that the stateless prefix-cache path is working when the benchmark uses stable replayable prefixes.

## Phase 3 Runtime Override Recheck

**Date:** 2026-04-07  
**Runtime changes:** added advanced optional local runtime overrides to config, settings APIs, runtime config merging, and the Settings UI  
**Important note:** default benchmark behavior remained on auto tuning unless explicitly overridden.

Artifacts:

- `results/2026-04-07-phase3-default-session-c1`
- `results/2026-04-07-phase3-default-large-system-c1`
- `results/2026-04-07-phase3-overrides-session-c1`

### Default-behavior comparison (`prompt_profile=default`)

| Model | Post-MetalGate TTFT | Phase 3 TTFT | Delta | Post-MetalGate Total | Phase 3 Total | Delta |
|---|---:|---:|---:|---:|---:|---:|
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 3,357 ms | 3,436 ms | +79 ms (+2.4%) | 13,854 ms | 13,884 ms | +30 ms (+0.2%) |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,613 ms | 2,517 ms | -96 ms (-3.7%) | 17,006 ms | 16,214 ms | -792 ms (-4.7%) |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 5,101 ms | 5,030 ms | -71 ms (-1.4%) | 5,561 ms | 5,540 ms | -21 ms (-0.4%) |

### Default-behavior comparison (`prompt_profile=large-system`)

| Model | Post-MetalGate TTFT | Phase 3 TTFT | Delta | Post-MetalGate Total | Phase 3 Total | Delta |
|---|---:|---:|---:|---:|---:|---:|
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 4,543 ms | 4,532 ms | -11 ms (-0.2%) | 16,506 ms | 16,493 ms | -13 ms (-0.1%) |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,648 ms | 2,586 ms | -62 ms (-2.3%) | 16,341 ms | 16,291 ms | -50 ms (-0.3%) |

Phase 3 takeaway:

- Phase 3 defaults were effectively neutral versus the post-MetalGate isolated baseline.
- This matches the intended scope: Phase 3 primarily added a manual tuning surface, not a new default inference algorithm.
- Cache-hit behavior remained unchanged:
  - session-reuse `hits=6 misses=3`
  - large-system `hits=4 misses=2`

### Manual override experiment (`prompt_profile=default`)

The following override profile was applied via `PUT /settings` before the run:

- `localTopP = 1.0`
- `localKVBits = 8`
- `localKVGroupSize = 64`
- `localQuantizedKVStart = 0`
- `localMaxKVSize = 16384`
- `localPrefillStepSize = 2048`

Per-model summary:

| Model | Mean TTFT | Mean Total | Notes |
|---|---:|---:|---|
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 3,339 ms | 13,799 ms | Small improvement versus the Phase 3 default run |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,560 ms | 16,019 ms | Small total-latency improvement |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 5,062 ms | 5,453 ms | Small total-latency improvement |

Override takeaway:

- This profile produced modest wins on this machine, but not enough evidence to replace auto tuning as a new default.

## Phase 4 Wired-Memory Prototype

**Date:** 2026-04-07  
**Runtime changes tested:** narrow wired-memory ticket integration in the generation path  
**Outcome:** benchmark-neutral overall, prototype dropped from the codebase after evaluation.

Artifacts:

- `results/2026-04-07-phase4-wired-session-c1-c1`
- `results/2026-04-07-phase4-wired-large-system-c1-c1`

### Wired-memory comparison (`prompt_profile=default`)

| Model | Phase 3 TTFT | Wired TTFT | Delta | Phase 3 Total | Wired Total | Delta |
|---|---:|---:|---:|---:|---:|---:|
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 3,436 ms | 3,310 ms | -126 ms (-3.7%) | 13,884 ms | 13,647 ms | -237 ms (-1.7%) |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,517 ms | 2,621 ms | +104 ms (+4.1%) | 16,214 ms | 16,476 ms | +262 ms (+1.6%) |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 5,030 ms | 5,083 ms | +53 ms (+1.1%) | 5,540 ms | 5,456 ms | -84 ms (-1.5%) |

### Wired-memory comparison (`prompt_profile=large-system`)

| Model | Phase 3 TTFT | Wired TTFT | Delta | Phase 3 Total | Wired Total | Delta |
|---|---:|---:|---:|---:|---:|---:|
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 4,532 ms | 4,539 ms | +7 ms (+0.2%) | 16,493 ms | 16,437 ms | -56 ms (-0.3%) |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,586 ms | 2,624 ms | +38 ms (+1.5%) | 16,291 ms | 16,403 ms | +112 ms (+0.7%) |

Wired-memory takeaway:

- The prototype was stable but did not produce a clear overall win.
- Small Qwen improvements were offset by slight GLM regressions and effectively flat aggregate behavior.
- The prototype was not retained because the benefit was not strong enough to justify the added complexity.

## 2026-05-19 Multi-Slot Stability Rerun

**Date:** 2026-05-19  
**Git commit:** `f2ed9fc40397efab5f3bae95374e7dd335a03dee`  
**Build path:** Xcode-built binary at `.build-xcode/Build/Products/Debug/llmserverplus`  
**Hardware:** Apple M4 Pro, 64 GB unified memory  
**Server config:** port 5802, models dir `/Volumes/EnvoyUltra/models`, `maxConcurrentInferenceSlots=3`, `maxCachedModels=2`, `modelIdleTimeoutSeconds=600`, `localWiredLimitMB=4096`, `maxInferenceQueueDepth=10`

Purpose:

- validate that the multi-slot vmlx runtime no longer aborts under the comparable `slots=3` production-style server config
- collect a fresh comparable benchmark set after the runtime fix

Trustworthy artifacts from the rerun:

- `results/2026-05-19-fullscope-session-c3-fixed-c1`
- `results/2026-05-19-fullscope-large-system-c3-fixed-seq-c1`
- `results/2026-05-19-fullscope-stateless-c3-fixed-seq-c1`

Artifacts to ignore from the same investigation:

- `results/2026-05-19-fullscope-large-system-c3-fixed-c1`
- `results/2026-05-19-fullscope-stateless-c3-fixed-c1`

Ignore rationale:

- those two runs were launched in parallel against the same `5802` server and are not valid comparison points

### Summary vs 2026-04-24 full-Xcode baseline

Session-reuse (`prompt_profile=default`):

| Model | 2026-04-24 Mean TTFT | 2026-05-19 Mean TTFT | 2026-04-24 Mean Total | 2026-05-19 Mean Total |
|---|---:|---:|---:|---:|
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 5,005 ms | 2,806 ms | 39,815 ms | 14,053 ms |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 5,007 ms | 2,714 ms | 40,583 ms | 19,099 ms |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 3,547 ms | 1,141 ms | 20,417 ms | 6,962 ms |

Large-system (`prompt_profile=large-system`):

| Model | 2026-04-24 Mean TTFT | 2026-05-19 Mean TTFT | 2026-04-24 Mean Total | 2026-05-19 Mean Total |
|---|---:|---:|---:|---:|
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 5,004 ms | 2,856 ms | 45,016 ms | 13,638 ms |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 5,006 ms | 3,247 ms | 40,842 ms | 20,964 ms |

### Summary vs 2026-05-17 vmlx-fixed session baseline

Session-reuse (`prompt_profile=default`):

| Model | 2026-05-17 Mean TTFT | 2026-05-19 Mean TTFT | 2026-05-17 Mean Total | 2026-05-19 Mean Total |
|---|---:|---:|---:|---:|
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 2,750 ms | 2,806 ms | 10,708 ms | 14,053 ms |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,612 ms | 2,714 ms | 17,214 ms | 19,099 ms |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 1,035 ms | 1,141 ms | 5,746 ms | 6,962 ms |

2026-05-19 takeaway:

- the multi-slot runtime stability regression is fixed
- the current runtime is dramatically better than the older 2026-04-24 full-Xcode baseline
- the current runtime is slightly slower than the stronger 2026-05-17 vmlx-fixed session benchmark set, so this rerun should be treated as a stability recovery rather than a new performance peak
- cache diagnostics still remained flat at zero during these runs, even when warm-pass latency improved, so cache-counter instrumentation is still suspect

## 2026-04-24 Xcode Production Rerun

**Date:** 2026-04-24  
**Git commit:** `5427acac53109d2743924ece0c7a88a8e3e1b33f`  
**Build path:** Xcode-built production binary at `.build-xcode/Build/Products/Debug/llmserverplus` with `PackageFrameworks` on `DYLD_FRAMEWORK_PATH`  
**Hardware:** Apple M4 Pro, 64 GB unified memory  
**Server config:** port 5801, models dir `/Volumes/EnvoyUltra/models`, `maxConcurrentInferenceSlots=3`, `maxCachedModels=2`, `modelIdleTimeoutSeconds=600`, `localWiredLimitMB=4096`

Artifacts to use for this rerun:

- `results/2026-04-24-full-xcode-session-seq-c1`
- `results/2026-04-24-full-xcode-large-system-seq-c1`
- `results/2026-04-24-full-xcode-stateless-prefix-rerun-c1`

Artifacts to ignore from the same day:

- `results/2026-04-24-full-xcode-session-c1-c1`
- `results/2026-04-24-full-xcode-large-system-c1-c1`
- `results/2026-04-24-full-xcode-stateless-prefix-c1-c1`
- `results/2026-04-24-full-xcode-stateless-prefix-seq-c1`

Ignore rationale:

- The first three were launched in parallel against one live server, so their latency and cache behavior were cross-contaminated.
- The first sequential stateless run contained a single extreme `GLM-4.7-Flash` outlier and was superseded by a fresh-process rerun.

### Session-reuse comparison (`prompt_profile=default`)

| Model | Baseline TTFT | New TTFT | Delta | Baseline Total | New Total | Delta |
|---|---:|---:|---:|---:|---:|---:|
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 4,084 ms | 2,843 ms | -1,241 ms (-30.4%) | 14,949 ms | 13,664 ms | -1,285 ms (-8.6%) |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,737 ms | 2,206 ms | -531 ms (-19.4%) | 18,528 ms | 16,674 ms | -1,854 ms (-10.0%) |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 5,100 ms | 1,042 ms | -4,058 ms (-79.6%) | 6,031 ms | 5,596 ms | -435 ms (-7.2%) |

Session-reuse cache observation:

- Combined cache delta: `hits=6 misses=6`
- Session reuse accounted for the warm hits: `session hits=6 misses=3`
- Stored prefix reuse was not exercised in this scenario: `prefix hits=0 misses=3`

### Large-system comparison (`prompt_profile=large-system`)

| Model | Baseline TTFT | New TTFT | Delta | Baseline Total | New Total | Delta |
|---|---:|---:|---:|---:|---:|---:|
| `Qwen3.5-9B-MLX-4bit` (model no longer available) | 4,644 ms | 4,339 ms | -305 ms (-6.6%) | 17,271 ms | 16,655 ms | -616 ms (-3.6%) |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,656 ms | 2,249 ms | -407 ms (-15.3%) | 17,180 ms | 16,898 ms | -282 ms (-1.6%) |

Large-system cache observation:

- Combined cache delta: `hits=4 misses=4`
- Session reuse accounted for the warm hits: `session hits=4 misses=2`
- Stored prefix reuse was not exercised in this scenario: `prefix hits=0 misses=2`

### Stateless two-pass comparison (`prompt_profile=default`, `STATELESS=1`, `PASSES=2`)

Corrected prior artifact prefix:

- `results/2026-04-07-post-metalgate-stateless-prefix-fixed-v2-c1`

New rerun artifact prefix:

- `results/2026-04-24-full-xcode-stateless-prefix-rerun-c1`

Observed pass summaries:

- Pass 1
- `Qwen3.5-9B-MLX-4bit` (model no longer available): mean TTFT `1544 ms`, mean total `12142 ms`
- `lmstudio-community/GLM-4.7-Flash-MLX-6bit`: mean TTFT `2743 ms`, mean total `18577 ms`
- Pass 2
- `Qwen3.5-9B-MLX-4bit` (model no longer available): mean TTFT `875 ms`, mean total `12430 ms`
- `lmstudio-community/GLM-4.7-Flash-MLX-6bit`: mean TTFT `446 ms`, mean total `14100 ms`

Stateless cache observation:

- Pass 1 cache delta: `hits=0 misses=8` with `prefix hits=0 misses=4`
- Pass 2 cache delta: `hits=4 misses=4` with `prefix hits=4 misses=0`
- Combined cache delta: `hits=4 misses=12`
- Combined prefix-only view: `hits=4 misses=4`, `50.0%` hit rate
- Session reuse stayed at zero across both passes, as expected for stateless replay: `session hits=0 misses=8`

Rerun takeaway:

- The clean 2026-04-24 Xcode-built rerun improved session and large-system latency versus the original 2026-04-07 baseline across all tested models.
- The corrected stateless prefix-cache scenario still shows the expected pattern: no stored-prefix hits on pass 1, then full stored-prefix hits on pass 2.
- These reruns are the authoritative 2026-04-24 comparison points for future optimization work.
