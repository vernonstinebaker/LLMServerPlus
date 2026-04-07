# Local Inference Performance Summary

This document summarizes the benchmark-backed outcome of the local inference evaluation work tracked in `PLAN.md`.

It is intentionally short. For raw benchmark details, artifact naming, and scenario-specific tables, see:

- `NEW-BASELINE.md`
- `BENCHMARK-BASELINE.md`
- `results/*.results.json`
- `results/*.results.csv`

## Benchmark Setup

Primary harness:

- `Scripts/benchmark/benchmark_models.py`
- `Scripts/benchmark/run_bench.sh`

Benchmark style:

- real OpenAI-compatible HTTP endpoint
- Xcode-built MLX runtime for live inference
- 3-turn session-reuse scenario
- large-system-prompt scenario
- stateless 2-pass prefix-cache scenario
- reasoning-aware SSE parsing
- structured metadata and JSON/CSV artifacts under `results/`

Primary machine used for the 2026-04-07 evaluation set:

- Apple M4 Pro
- 64 GB unified memory

## What Mattered

### 1. Upstream MLX updates plus Metal serialization

This was the clearest benchmark-backed improvement.

Kept changes:

- newer upstream `mlx-swift`
- minimal `MetalGate` serialization in the inference backend

Observed outcome versus the original 2026-04-07 baseline:

- session-reuse benchmark
  - Qwen3.5-9B TTFT: `4084 ms` -> `3357 ms` (`-17.8%`)
  - Qwen3.5-9B total: `14949 ms` -> `13854 ms` (`-7.3%`)
  - GLM-4.7-Flash TTFT: `2737 ms` -> `2613 ms` (`-4.5%`)
  - GLM-4.7-Flash total: `18528 ms` -> `17006 ms` (`-8.2%`)
- large-system benchmark
  - Qwen3.5-9B TTFT: `4644 ms` -> `4543 ms` (`-2.2%`)
  - GLM-4.7-Flash TTFT: `2656 ms` -> `2648 ms` (`-0.3%`)
  - both tested models improved in total latency by about `4-5%`

Conclusion:

- This was a real win and is worth keeping.

### 2. Benchmark harness fixes

The benchmark harness changes were not runtime optimizations, but they were necessary to make later decisions trustworthy.

What changed:

- reasoning tokens are now counted via `delta.reasoning_content`
- structured JSON error payloads returned with HTTP 200 are treated as failures
- named prompt profiles replaced ad hoc runs
- run metadata and artifact retention were standardized

Conclusion:

- These changes made the later keep/drop decisions credible.

### 3. Prefix-cache validation

The stateless prefix-cache path turned out to be working once the benchmark used stable replayable prefixes.

Corrected stateless 2-pass result:

- pass 1 delta: `hits=0 misses=4`
- pass 2 delta: `hits=4 misses=0`
- combined hit rate: `50.0%`

Conclusion:

- The earlier zero-hit result was a benchmark-design artifact, not a broken cache path.

## What Was Worth Keeping But Not As A Performance Claim

### Phase 3: advanced local runtime overrides

Kept changes:

- optional overrides for local runtime tuning in config/settings

Observed outcome:

- default behavior stayed effectively neutral versus the post-MetalGate baseline
- one manual override profile showed small wins on this machine, but not enough evidence to replace auto tuning

Conclusion:

- Keep as a tuning surface, not as a claimed default-speed improvement.

### Phase 5: upstream tool-call processing

Kept changes:

- upstream `ToolCallProcessor`
- propagated `toolCallFormat`
- removed local parser maintenance

Observed outcome:

- this was primarily a correctness and maintenance change, not a latency optimization
- external server behavior was preserved

Conclusion:

- Keep for compatibility and reduced parser churn, not for benchmark speed.

## What Did Not Justify Landing As A Runtime Optimization

### Phase 4: wired-memory prototype

Observed outcome:

- small Qwen gains
- slight GLM regressions
- effectively neutral overall

Conclusion:

- rejected and removed from the codebase

### Phase 6: tokenizer-loader rewrite

Observed outcome:

- `llmserverplus` already used the same underlying `swift-transformers` `AutoTokenizer` bridge pattern that Osaurus had adopted
- no model-compatibility issue was traced to a loader difference

Conclusion:

- no rewrite landed

## What Osaurus Claims Did Not Materially Translate Yet

### Osaurus forked MLX dependencies

The paired Osaurus fork swap compiled, but it was not a drop-in win in `llmserverplus`.

Observed outcome:

- runtime aborted on first real generation with a Metal command-buffer assertion
- meaningful throughput benchmarking was blocked until integration fixes would exist

Conclusion:

- not adopted

### TurboQuant / low-level dependency claims

Osaurus publicly claimed improvements such as:

- TurboQuant KV cache
- fewer Metal dispatches
- compiled activations
- GPU memory pinning
- bf16 MoE improvements

Current status in `llmserverplus`:

- these were not validated as app-layer changes in this repo
- any real benefit would likely come from dependency behavior, not server-layer refactors
- no benchmark-backed adoption decision was made beyond the upstream MLX update plus Metal serialization work

Conclusion:

- treat these as unverified for `llmserverplus` until a concrete dependency diff and benchmark win are demonstrated.

## Bottom Line

The benchmark-backed outcome was narrower than the broad Osaurus release claims.

What clearly mattered in `llmserverplus`:

- upstream MLX refresh
- Metal serialization guardrails
- benchmark harness accuracy fixes

What was useful but not a default-speed win:

- advanced runtime overrides
- upstream tool-call processing

What was evaluated and not adopted:

- wired-memory prototype
- tokenizer-loader rewrite
- Osaurus forked MLX dependencies
