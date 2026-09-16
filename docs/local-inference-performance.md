# Local Inference Performance Summary

This document summarizes the benchmark-backed outcome of the local inference evaluation work.

It is intentionally short. For raw benchmark details, artifact naming, and scenario-specific tables, see:

- `NEW-BASELINE.md`
- `results/*.results.json`
- `results/*.results.csv`

## Benchmark Setup

Primary harness:

- `Scripts/benchmark/run_bench.sh`

Implementation note:

- `Scripts/benchmark/benchmark_models.py` is the internal implementation behind the shell entrypoint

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

## Current Reconciled Runtime

The current known-good dependency pair is official `ml-explore/mlx-swift`
declared from `0.31.4` (lock-file resolution: `0.31.6`, revision
`0bb916c67f4b9e5c682cbe02a42c701c93ab5021`) and
`vernonstinebaker/vmlx-swift-lm`
`983d12e070f00a7232182c40fb440c25a2b87134`.

- Gemma 4 unified 12B 8-bit and bf16 bundles now load and complete local
  benchmark runs. This supersedes older unsupported-model statements.
- The pre-reconciliation benchmark tables below are retained as historical
  observations. They are not a direct performance comparison with the current
  dependency pair.
- `Scripts/benchmark/run_bench.sh` selects a local matrix by default. Set
  `BENCHMARK_SUITE=remote` for the configured remote-provider matrix. Do not
  put provider keys in benchmark commands or committed artifacts.
- MiniMax M3 validates after provider configuration correction, but the full
  remote matrix has not yet been rerun with that corrected configuration.

## What Mattered

### 1. Upstream MLX updates plus Metal serialization

This was the clearest benchmark-backed improvement.

Kept changes:

- newer upstream `mlx-swift`
- minimal `MetalGate` serialization in the inference backend

Observed outcome versus the original 2026-04-07 baseline:

- session-reuse benchmark
  - `Qwen3.5-9B-MLX-4bit` (model no longer available) TTFT: `4084 ms` -> `3357 ms` (`-17.8%`)
  - `Qwen3.5-9B-MLX-4bit` (model no longer available) total: `14949 ms` -> `13854 ms` (`-7.3%`)
  - GLM-4.7-Flash TTFT: `2737 ms` -> `2613 ms` (`-4.5%`)
  - GLM-4.7-Flash total: `18528 ms` -> `17006 ms` (`-8.2%`)
- large-system benchmark
  - `Qwen3.5-9B-MLX-4bit` (model no longer available) TTFT: `4644 ms` -> `4543 ms` (`-2.2%`)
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

### Historic vMLX fork integration

At the time of these runs, `llmserverplus` used the Osaurus
`vmlx-swift-lm` / `mlx-swift` fork set. The current reconciled pair is listed
above.

Observed outcome from the latest production-style reruns:

- the multi-slot Metal assertion was fixed by disabling compiled batch decode on multi-slot batch engines
- the current vmlx-based runtime is substantially faster than the older 2026-04-24 full-Xcode baseline
- the current vmlx-based runtime is not yet a clear speed win versus the stronger 2026-05-17 vmlx-fixed session benchmark set

Conclusion:

- adopted, but current documentation should treat the main value as correctness plus a strong improvement over the older baseline, not as a settled new performance peak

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

- treat specific low-level claims as unverified at the app layer until they show up as repeatable benchmark wins in this repo.

## Third-Party Comparison: mlx-serve 26.9.3 (2026-09-16)

Head-to-head against mlx-serve 26.9.3 (Zig, single prebuilt binary, no install)
on `mlx-community/Qwen3.8-27B-4bit`, same host (M4 Pro, 64 GB), same harness
(`Scripts/benchmark/benchmark_models.py`, profile `default`, `max_tokens` 300,
concurrency 1, session-reuse). Artifacts: `results/2026-09-16-mlxserve-compare-*`.

mlx-serve serves the same weights under the same model id and tolerates the
harness's non-standard `session_id` / `include_reasoning` fields, so the existing
harness drives it unmodified through `--base-url`.

### Outcome

- Warm TTFT (turns 2-3): mlx-serve `3846-3885 ms` vs `llmserverplus`
  `4638-4793 ms` — mlx-serve about 18% lower
- Decode throughput: parity. Per-turn decode excluding TTFT, `61.9-70.7` vs
  `61.0-74.8` chars/s — ranges overlap
- Total on equal-length turns (1-2): mlx-serve `22.8-25.3 s` vs `26.2-31.3 s`
  (about 8-18% lower)
- Not replacement-grade: the gap sits inside `llmserverplus`'s own stored spread
  for this model (`27244-33515 ms` on identical config)

The pooled-total comparison reads `-29%`, but that is mostly an artifact. On
turn 3 mlx-serve emits ~470 chars while `llmserverplus` emits ~1430 (its turns
hit the 300-token cap). Compare only turns 1-2, where output length is within
about 10%.

### Where the gap actually comes from

Warm TTFT versus prompt length, `max_tokens=1`, prefix cache defeated with
unique prompt openings, per-size shape warmup discarded:

| prompt tokens | mlx-serve | llmserverplus | ratio |
|---:|---:|---:|---:|
| 231 | 2911 ms | 3241 ms | 1.11 |
| 836 | 8359 ms | 8871 ms | 1.06 |
| 3146 | 28219 ms | 30985 ms | 1.10 |
| 9416 | 84987 ms | 102505 ms | 1.21 |

Linear fit: mlx-serve `8.94 ms/token` (112 tok/s), `llmserverplus`
`10.87 ms/token` (92 tok/s). Slope ratio `1.22`; intercept is ~0 and comparable.

The gap is prefill throughput, not fixed per-request overhead.

### Ruled out

- Prefix-cache reach (`maxPrefixKeyTokens: 512`). Defeating the prefix cache did
  not close the gap — it persisted and scaled with prompt tokens.
- Tokenize / chat-template caching. Same reasoning: a caching difference would
  appear as a constant offset, not a slope.
- PLD. mlx-serve's `--no-pld` is indistinguishable from its shipping defaults
  (`70.6` vs `71.5` chars/s).

### Not available on the other side

mlx-serve reports `mtp_available: false` for this checkpoint. Its `--drafter`
covers DFlash and Gemma-assistant only; native MTP needs an in-model-dir
`mtp.safetensors` sidecar with `mtp.*`-prefixed keys, while the standalone
`mlx-community/Qwen3.8-27B-MTP-4bit` ships unprefixed keys (`fc.weight`,
`layers.0.*`). No mlx-serve arm corresponds to our MTP baseline.

### Suggested order of investigation

1. Long-context correctness: `2026-09-16-phase45-qwen-long-context-{guarded,head}`
   both report `0/1` sessions succeeded. Likely a bigger available win than a
   20% prefill gap.
2. Prefill chunking in vMLX. mlx-serve defaults `--prefill-chunk 8192`; the gap
   is 6-11% below that boundary and 21% above it (9416 tokens). Suggestive only
   (n=4, noisy at 836 tokens), but it is the one engine-level knob that is cheap
   to test and directly A/B-able with the same sweep.
3. Whatever survives chunking is 4-bit matmul/attention prefill efficiency —
   upstream `mlx-swift`, cherry-pick territory under the quarry-do-not-pin
   policy in `AGENTS.md`.

Caveats: n=3-4 per point; chars/s used as a token proxy because mlx-serve does
not return `usage` in SSE without `stream_options`; both engines prefill at only
about 8x their decode rate, so there is headroom on both sides.

## Bottom Line

The benchmark-backed outcome remains narrower than the broad dependency-level claims.

What clearly mattered in `llmserverplus`:

- upstream MLX refresh
- Metal serialization guardrails
- multi-slot compile guardrails for the batched runtime
- benchmark harness accuracy fixes

What was useful but not a default-speed win:

- advanced runtime overrides
- upstream tool-call processing

What was evaluated and not adopted:

- wired-memory prototype
- tokenizer-loader rewrite

Current benchmark caveat:

- cache diagnostics still read as flat zero in the latest `2026-05-19` reruns even when warm-pass latency improves, so cache-counter instrumentation still needs separate investigation
