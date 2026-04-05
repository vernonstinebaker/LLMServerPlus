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

---

## Phase 4: Prefix Cache Extension (data-driven)

**Hard gate:** Phase 2.1 must be shipped and have produced observability data against a real or
representative workload before this phase begins. If the miss-rate data does not show a significant
gap attributable to the current system-prompt-only prefix key, this phase should be deferred
further.

### 4.1 Extend prefix cache key to cover multi-turn conversation history

**Files:** `Sources/Inference/GenerationHelpers.swift`, `Sources/Inference/KVCacheStore.swift`,
`Sources/Inference/MLXGenerationBackend.swift`

**Current state:** The prefix hash is computed from `systemContent + sorted tool names`
(`GenerationHelpers.swift` lines ~50–55). This covers repeated identical system prompts but misses
prefix reuse across multi-turn conversations where the user message history repeats.

**Assessment guidance:** Both assessments say to extend the existing prefix cache, not build a
second system. AGENT2 explicitly warns against rolling-hash longest-prefix-match machinery until
hit-rate data justifies the complexity.

**Change (conservative first step):**
1. Extend the prefix key computation to also hash the tokenized prefix of the conversation messages
   up to a configurable maximum token count (e.g., `maxPrefixKeyTokens`, default 512). Combine
   these tokens with the existing system content hash.
2. Keep the `KVCacheStore` storage and SSD-persistence layer unchanged. The prefix key remains a
   string hash; only the hash input changes.
3. On a cache hit, validate that the stored `tokenIds` array matches the key's token prefix before
   restoring KV state, to guard against hash collisions.

**Do not** implement rolling-hash longest-prefix-match scanning. The token-level hash extension
above captures the common multi-turn reuse case with minimal complexity.

**Tests required:**
- Unit: Two requests with identical conversation history prefixes produce the same prefix key.
- Unit: Two requests with the same system prompt but different conversation histories produce
  different prefix keys.
- Unit: A hash collision produces a cache miss (validation rejects mismatched token arrays).
- Integration: The second request in a multi-turn conversation reuses the prefix cache entry from
  the first request.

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
6. Phase 4.1 must not begin until Phase 2.1 observability data confirms the current prefix key is
   missing significant real-world reuse. This is a hard gate, not a suggestion.

## Recommended Phase Order

1. **Phase 4.1** — Multi-turn prefix cache extension (only after Phase 2.1 observability data exists).
