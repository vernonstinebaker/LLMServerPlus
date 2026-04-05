# LLMServerPlus Improvement Plan

> Revised against the current codebase, `OPTIMIZE.md`, `AGENT1-ASSESSMENT.md`, and `AGENT2-ASSESSMENT.md` on 2026-04-05.
> Previous phases 1–2 and selected phase 3–4 items are fully implemented and removed.
> The deferred section has been reviewed and re-evaluated; only items with clear repo-local scope and
> assessment backing are promoted to active phases.

---

## Already Done

- Phase 1.1: SSE encoding failures surfaced; `writeChunk<T>` return value checked at all call sites.
  Committed `b7406fb6`.
- Phase 1.2: Loop-detection finish reason threaded through the API. `x_loop_detected: true` appears
  in the `usage` object when the n-gram loop check fires; `finish_reason` stays `"stop"`.
  Committed `40505963`.
- Phase 3.1: Ownership boundary comment blocks added to `ModelRuntime.swift`,
  `MLXGenerationBackend.swift`, and `GenerationHelpers.swift`. No duplicated logic found.
  `swiftPMStressCommandSmoke` test gated behind `LLMSERVERPLUS_ENABLE_SWIFTPM_INFERENCE_TESTS=1`.
  Committed `508e37ad`.
- Phase 4.2: Verified that `TokenIterator.convertToToken` in `mlx-swift-lm` already slices to
  last-position logits (`logits[0..., -1, 0...]`). No app-layer change needed. Added verification
  comment to `MLXGenerationEngine.swift`. Committed `c22b6575`.
- Phase 4.1: Extended prefix cache key to cover multi-turn conversation history tokens. Added
  `maxPrefixKeyTokens` config field (default 512). Early tokenization in `MLXGenerationBackend`
  produces an extended hash used for both cache lookup and post-generation storage, enabling
  stateless requests with the same conversation prefix to reuse KV cache state. Committed `2df156e3`.

---

## Deferred / Research Only

These items must not be treated as normal implementation tasks. Each entry states why.

**Continuous batching:**
Both assessments classify this as the highest-risk item. The current generation path depends on
`MLXLMCommon.TokenIterator` and `generateTokenTask`. A correct batched engine requires per-slot KV
state management, batched forward passes, and position-ID handling below what this repo currently
owns. Defer until upstream MLX APIs provide explicit batched-decode support.

**Custom KV cache quantization:**
`MLXLMCommon` already provides `QuantizedKVCache`. Implementing custom INT8/INT4 block quantization
in `KVCacheStore` or `MLXGenerationEngine` would duplicate upstream work. User-facing KV cache
policy configuration is already complete (`KVCachePolicy`, `ServerConfig.kvCachePolicy`).

**Custom sliding-window KV cache:**
`MLXLMCommon` uses `RotatingKVCache` when `maxKVSize` is set, and `KVCacheStore` already
deep-copies `RotatingKVCache`. Behavior when context exceeds `maxKV` is defined by upstream.
A custom `SlidingWindowKVCache` would duplicate upstream work.

**Async CPU/GPU pipeline engine:**
Both assessments rate this as low ROI on Apple Silicon unified memory. The autoregressive dependency
(next token requires previous logits) limits real overlap. The current actor/Task split between
`MLXGenerationEngine` and `StreamAccumulator` already decouples downstream work from the decode
loop. Defer until profiling demonstrates a measurable CPU-side bottleneck.

**Skip-logits prefill rewrite:**
Phase 4.2 verified that `MLXLMCommon.TokenIterator` already performs last-position logit slicing.
No app-layer change is needed or warranted.

**Worst-case graph reservation:**
The claim that a dummy forward pass plus `Memory.clearCache()` preserves compute-graph allocations
is unproven for MLX/Metal. Both assessments say to benchmark for fragmentation and allocation
failures before enabling this as a feature. Defer until a real workload demonstrates the problem.

**Model warm-pool / predictive loading:**
Existing `modelIdleTimeoutSeconds` + `maxCachedModels` cover the common use case. On Apple Silicon,
OS file cache (mmap) is the relevant lever for faster reload, not a custom warm pool. Defer until
cold-load latency is measured as a real pain point.

**Permuted V-cache / cache padding to token boundaries:**
Metal kernel-level optimizations. Whether they help depends on MLX's internal attention kernel
layout, which requires Metal-level profiling. Wrong layer for this repo.

**NUMA-aware scheduling:**
Not applicable to Apple Silicon (unified memory, no NUMA). Irrelevant unless a Linux port is
planned.

**Request coalescing for identical prompts:**
Semantics around streaming, per-request cancellation, session state, tool calls, and varying
sampling parameters make this significantly harder than it appears. Narrow use case. Defer.

**Grammar-constrained local sampling (`response_format: json_object`):**
`ResponseFormat` is parsed and forwarded for provider requests but not acted upon during local MLX
generation. This is a documented product correctness gap, not a pipeline optimization. A correct
implementation requires constrained decoding (grammar → token-mask machinery) or structured
post-processing (simpler but brittle). Do not address here; schedule separately if JSON-mode
correctness for local models becomes a product requirement.

---

## Execution Rules

1. Do not implement deferred items as routine refactors.
2. Each phase must leave `swift build` and `swift test` green before the next phase begins.
3. Tests are part of each item's Definition of Done — write them alongside the implementation, not
   after.
4. If a change affects a public HTTP route, header, or config payload, update `API.md` in the same
   change set.
5. Keep changes minimal and aligned with existing module boundaries.

## Recommended Phase Order

All active phases are complete. Refer to the Deferred / Research Only section for future work.
