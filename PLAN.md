# LLMServerPlus Improvement Plan

> Revised against the current codebase, `OPTIMIZE.md`, `AGENT1-ASSESSMENT.md`, and `AGENT2-ASSESSMENT.md` on 2026-04-05.
> Previous phases 1–2 and selected phase 3–4 items are fully implemented and removed.
> The deferred section has been reviewed and re-evaluated; only items with clear repo-local scope and
> assessment backing are promoted to active phases.

---

## Already Done

The following were planned and are confirmed implemented. They must not be re-scheduled.

- Queue telemetry wiring in `MLXService` and `ModelServiceRouter` (`queueDepth()`, `activeSlotCount()`).
- Backpressure headers (`X-Queue-Depth`, `X-Active-Slots`, `X-Queue-Max`, `X-Max-Slots`, `Retry-After`)
  across all three handlers (OpenAI, Anthropic, Gemini).
- `GET /queue/status` endpoint.
- Queue telemetry semantics for provider-routed requests wired through `ModelServiceRouter`.
- Provider health probing in `ProvidersHandler`.
- `/models/health` aligned to validated local-model count.
- `ModelInfo.Format` kept as-is.
- `maxPrefixCachesPerModel` configurable in `ServerConfig` and wired through `KVCacheStore`.
- `KVCachePolicy` enum (`auto`, `int8`, `disabled`) implemented in `KVCachePolicy.swift`, wired through
  `ServerConfig.kvCachePolicy` → `RuntimeConfig.snapshot(policy:)` → `kvBits`, documented in `API.md`.
- Loop-detection n-gram check in `StreamAccumulator.Iterator` (lines 161–169). The detection fires
  correctly; the API-surface finish signal is the remaining gap (see Phase 1.2).
- `MenuBarViewModel` quit action passed at init time; no second-phase `configureActions`.
- `LLMServerPlusUI` carries no `Providers` dependency.

---

## Phase 1: Correctness — SSE Failure Visibility and Loop Finish Signal

Both items are self-contained, low-risk, and fix observable holes in current behavior.

### 1.1 Surface SSE encoding failures to callers

**Files:** `Sources/ServerCore/SSEStream.swift`, `Sources/ServerCore/AnthropicHandler.swift`,
`Sources/ServerCore/GeminiHandler.swift`, `Sources/ServerCore/OpenAIHandler.swift`

**Current state:** `SSEStream.writeChunk<T: Encodable>` is `@discardableResult` and silently logs
a failure then returns. Callers receive no signal; a failed chunk produces a silent drop, which can
leave clients with a truncated or hanging stream.

**Change:**
1. Change the generic `writeChunk` overload to return `Bool` indicating whether encoding and write
   succeeded.
2. Update every call site in all three handlers to check the return value; on failure, terminate the
   stream immediately via `SSEStream.writeError` + `SSEStream.writeDone`.
3. Leave the `String`-overload signature (`writeChunk(_ json: String, ...)`) unchanged — it cannot
   fail at the encoding step. Only the generic `Encodable` overload needs the change.

**Tests required (write alongside the implementation):**
- Unit: `SSEStream.writeChunk` returns `false` when `JSONCoding.encodeString` fails (inject a
  non-encodable value or mock the encoder).
- Unit: Handler terminates the stream (calls `writeDone`) when `writeChunk` returns `false`.
- Integration: SSE stream ends with a well-formed `[DONE]` marker even when an intermediate chunk
  fails to encode.

---

### 1.2 Thread loop-detection finish reason through the API response

**Files:** `Sources/Inference/StreamAccumulator.swift`, the file defining `ModelRuntimeEvent` or
its finish/completion event type, `Sources/Inference/MLXService.swift`

**Current state:** When the n-gram loop check fires, `StreamAccumulator.Iterator` calls
`finish(cancelled: false)`. This produces the same event path as natural end-of-generation, so
`MLXService` emits `finishReason: "stop"`. Clients cannot distinguish a loop-terminated response
from a normal one.

**Change:**
1. Introduce a new internal finish reason (a case in the existing completion event type, or an
   extension to `ModelRuntimeEvent`) for loop-detected termination.
2. When the loop check fires in `StreamAccumulator.Iterator`, emit this new internal reason instead
   of the generic completed path.
3. In `MLXService`, map the loop-detected internal reason to `finishReason: "stop"` in the
   OpenAI-facing response — **do not introduce a non-standard `finish_reason` string**. Add an
   extension field `x_loop_detected: true` in the response `usage` object, clearly separated from
   the standard `finish_reason` field.
4. Update Anthropic and Gemini response formatting equivalently if those handlers surface finish
   reasons.

**Design rationale:** Preserving `"stop"` as the public `finish_reason` keeps strict OpenAI clients
working. The extension field is opt-in. Both assessments explicitly recommended against introducing
a non-standard `finish_reason` string.

**Tests required:**
- Unit: `StreamAccumulator.Iterator.next()` emits the loop-detected internal event after
  `2 * loopWindowSize` tokens that form a repeating n-gram.
- Unit: `StreamAccumulator` does not fire on normal varied prose text (use a sequence of at least
  128 tokens with no repetition).
- Unit: `MLXService` maps the loop-detected event to `finishReason: "stop"` with `x_loop_detected`
  set to `true`.
- Integration: A generation that would loop terminates with a well-formed response.

---

## Phase 2: Prefix Cache Observability

### 2.1 Add prefix cache hit/miss metrics

**Files:** `Sources/Inference/MLXGenerationBackend.swift`, `Sources/Inference/KVCacheStore.swift`,
plus either an extension to `GET /queue/status` or a new `GET /v1/diagnostics/cache` endpoint

**Current state:** The prefix cache is functional but completely opaque. There are no metrics for
hit rate, miss rate, warmup count, or invalidation count. Both assessments concluded that
measurement must precede any deeper cache work. Phase 3 (prefix cache extension) is gated on this
data.

**Change:**
1. Define a lightweight `PrefixCacheStats` value type with four integer counters: `hits`, `misses`,
   `warmups`, `invalidations`.
2. Accumulate counters inside `MLXGenerationBackend`'s existing `actor`/`async` boundary — no extra
   locking needed.
3. Increment:
   - `hits` when `getPrefixCache` returns a value before prefill.
   - `misses` when `getPrefixCache` returns nil and full prefill runs.
   - `warmups` when `scheduleWarmupIfNeeded` enqueues a warmup task.
   - `invalidations` when prefix caches are pruned or invalidated.
4. Expose the stats through a diagnostics route (extend `GET /queue/status` JSON or add
   `GET /v1/diagnostics/cache`) returning the four counters.
5. Stats are in-memory only; they reset on server restart. This is sufficient.
6. Update `API.md` to document the route and response shape.

**Tests required:**
- Unit: `hits` increments when `getPrefixCache` returns a non-nil value.
- Unit: `misses` increments when `getPrefixCache` returns nil.
- Unit: `warmups` increments when `scheduleWarmupIfNeeded` fires.
- Integration: The diagnostics endpoint returns a JSON body with all four counters and the correct
  shape.

---

## Phase 3: Structural Cleanup

### 3.1 Clarify `ModelRuntime` / `MLXGenerationBackend` ownership boundaries

**Files:** `Sources/Inference/ModelRuntime.swift`, `Sources/Inference/MLXGenerationBackend.swift`,
`Sources/Inference/GenerationHelpers.swift`

**Current state:** Both files carry model-cache and idle-eviction concepts. `MLXGenerationBackend`
manages LRU model caching (`maxCachedModels`, `prepareForModelSwitch`) and idle timeout.
`ModelRuntime` owns the request scheduler and slot dispatch. There is overlapping responsibility
for model lifecycle.

**Change:**
1. Document the intended ownership boundary in a brief comment block at the top of each file:
   - `ModelRuntime`: request scheduling, concurrency limits, queue management.
   - `MLXGenerationBackend`: model weight lifecycle (loading, caching, eviction).
2. Identify and eliminate any duplicated lifecycle or helper logic that lives in both files.
3. Move helpers that belong exclusively to one layer into that layer's file or a dedicated helper.
4. Do not change public interfaces or test contracts — this is an internal cleanup only.

**Tests required:**
- All existing tests must pass without modification after the cleanup.
- Add a unit test for any helper function that is moved or consolidated, if not already tested.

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

### 4.2 Verify skip-logit behavior in `MLXLMCommon.TokenIterator`

**Files:** `Sources/Inference/MLXGenerationEngine.swift`; upstream `mlx-swift-lm` source as
reference only (do not modify upstream).

**Current state:** The two-phase prefill path in `MLXGenerationEngine` already slices to the last
token's logits (`generationPrefixOutput.logits[0, -1, 0...]`). The standard path delegates to
`MLXLMCommon.generateTokenTask` / `TokenIterator`, whose internal logit handling is upstream and
unverified from within this repo. OPTIMIZE.md claims the standard path wastes compute by computing
logits for all tokens. Both assessments say verify before acting.

**Change:**
1. Read the relevant `mlx-swift-lm` source for `TokenIterator` and `generateTokenTask` to determine
   whether it already slices to the last-position logits during prefill.
2. If it already does: mark this item closed, add a one-line comment in `MLXGenerationEngine.swift`
   documenting the verification result.
3. If it does not: evaluate whether a last-position slice can be added by calling the model
   directly rather than via `TokenIterator`, and only proceed if the fix stays within
   `MLXGenerationEngine` without duplicating `TokenIterator` logic.

**Tests required (only if a code change results from step 3):**
- Unit: Output of the modified prefill path matches the original path (identical first sampled token
  for a fixed random seed).
- Performance: Prefill latency benchmark showing measurable improvement using a prompt of at least
  512 tokens.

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
Phase 4.2 is a verification step first. If `MLXLMCommon` already handles last-position slicing,
no app-layer change is needed.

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

1. **Phase 1.1** — SSE failure visibility (lowest risk, immediate correctness fix).
2. **Phase 1.2** — Loop detection finish signal (completes the existing loop detection feature).
3. **Phase 2.1** — Prefix cache observability (required gate for Phase 4.1).
4. **Phase 3.1** — ModelRuntime/Backend ownership cleanup (no behavioral change, reduces future risk).
5. **Phase 4.2** — Skip-logit verification (research step; low time cost; may close with no code change).
6. **Phase 4.1** — Multi-turn prefix cache extension (only after Phase 2.1 observability data exists).
