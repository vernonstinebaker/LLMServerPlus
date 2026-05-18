# MLX 0.31 Upgrade & Feature Integration Plan

> Historical note: this document predates the current `osaurus-ai/vmlx-swift-lm` migration work.
> The live migration plan is `VMLX-MIGRATION.md`. Treat the steps below as historical background,
> not as the current source of truth for dependency or runtime architecture decisions.

This document provides a detailed, step-by-step TDD implementation plan for upgrading
mlx-swift to 0.31.3 and integrating key features from mlx-lm 0.31.x and mlx-swift-lm 3.31.x.

Each step follows the Definition of Done from AGENTS.md:
1. Code compiles (`swift build`)
2. Tests pass (`swift test`)
3. Lint/typecheck clean (`swiftlint --strict`, `swiftformat --lint .`)
4. No unused imports or dead code (`periphery scan`)

---

## Current State

| Dependency | Current | Target |
|---|---|---|
| mlx-swift | `0f91939b` (pinned fork, ~0.30.x + compile fix) | `0.31.3` (upstream, includes fix natively) |
| mlx-swift-lm | `3.31.3` | `3.31.3` (already current) |
| swift-transformers | `1.1.6` | `1.1.9` (pinned by mlx-swift-lm 3.31.3) |
| swift-huggingface | `0.9.0` | `0.9.0` (compatible) |

---

## Phase 1: Upgrade mlx-swift Dependency

### Step 1.1: Switch from fork to upstream mlx-swift

**Why:** The custom fork (`vernonstinebaker/mlx-swift @ 0f91939b`) was created to fix
`mlx_detail_compile`/`mlx_closure_apply` return value checking. This fix is now in upstream
mlx-swift 0.31.1+ (PRs #358, #363, #367, #369). Switching eliminates a fork dependency.

**Actions:**
1. Edit `Package.swift` line 19:
   - Remove: `.package(url: "https://github.com/vernonstinebaker/mlx-swift", revision: "0f91939b7a35d1207d041ce4d517eb873d286315")`
   - Add: `.package(url: "https://github.com/ml-explore/mlx-swift", from: "0.31.3")`
2. Run `swift package update` to resolve new dependencies
3. Run `swift build` — fix any API breakage

**Expected API changes from 0.30.x → 0.31.3:**
- `QuantizedLinear.biases` is now `MLXArray?` (optional) — add `mode` parameter to quantization calls
- `Quantizable.toQuantized(groupSize:bits:)` now requires `mode:` parameter
- Memory API moved: `GPU.set(memoryLimit:)` → `Memory.set(limit:)` (already done in 0.30.6)
- `Module.update(parameters:)` now throws instead of crashing for incompatible parameters (0.29.1+)
- New `withWiredLimit` API available (0.30.6+)
- `MLXError` now provides a description (0.29.1+)

**Quality gates:**
- `swift build` succeeds
- `swift test` passes
- `swiftlint --strict` clean
- `swiftformat --lint .` clean

**Commit:** `refactor: switch from mlx-swift fork to upstream 0.31.3`

### Step 1.2: Update Package.resolved and verify dependency resolution

**Actions:**
1. Run `swift package update` to regenerate `Package.resolved`
2. Verify all transitive dependencies resolve without conflicts
3. Run `swift test` to confirm all 73 test files still pass

**Quality gates:**
- `swift build` succeeds
- `swift test` passes

**Commit:** `chore: update Package.resolved for mlx-swift 0.31.3`

### Step 1.3: Adapt to QuantizationMode API changes

**Why:** mlx-swift 0.29.1 introduced breaking quantization API changes: `QuantizedLinear` 
now has a `mode: QuantizationMode` property and `biases` is now `MLXArray?`. Any code
calling `quantized`/`toQuantized` needs the `mode:` parameter.

**Actions:**
1. Search codebase for `quantized(`, `toQuantized(`, `QuantizedLinear(` calls
2. Add `mode: .affine` parameter where needed (default for existing 4-bit quant)
3. Handle optional `biases` in any pattern matching on `QuantizedLinear`
4. Write/update unit tests for quantization code paths in `RuntimeConfig` and `KVCacheStore`

**Test first:**
- Write `RuntimeConfigTests.testQuantizationModeAffineByDefault()` verifying `makeParameters`
  produces correct `kvBits`/`kvGroupSize` for `.int8` and `.auto` policies
- Write `RuntimeConfigTests.testQuantizationModeExplicit()` verifying explicit override
  of `kvBits` in `Overrides`

**Quality gates:**
- `swift build` succeeds
- `swift test` passes
- `swiftlint --strict` clean

**Commit:** `fix: adapt quantization API to mlx-swift 0.31 QuantizationMode`

---

## Phase 2: Wired Memory Management

### Step 2.1: Add WiredMemoryManager actor

**Why:** mlx-swift 0.30.6 introduced `Memory.set(limit:)` and `withWiredLimit`. The 
`--expose` flag and large model serving currently rely on manual `iogpu.wired_limit_mb`
sysctl. The new API provides programmatic control with automatic cleanup.

**Actions:**
1. Create `Sources/Inference/WiredMemoryManager.swift`:
   ```swift
   public actor WiredMemoryManager {
       private var currentTicket: Memory.WiredMemoryTicket?
       
       public func setWiredLimit(bytes: Int64) async -> Bool { ... }
       public func release() { ... }
       public func currentLimit() -> Int64? { ... }
   }
   ```
2. Use `Memory.withWiredLimit` from mlx-swift for scoped wired memory increases
3. Fall back to `ProcessInfo.processInfo.physicalMemory` when no override is set

**Test first:**
- Write `WiredMemoryManagerTests.testDefaultReturnsPhysicalMemory()` — no override returns nil
- Write `WiredMemoryManagerTests.testSetWiredLimitStoresValue()` — setting a limit returns true on macOS 15+
- Write `WiredMemoryManagerTests.testReleaseClearsState()` — release clears ticket
- Write `WiredMemoryManagerTests.testScopedWithWiredLimit()` — `withWiredLimit` runs closure and cleans up

**Quality gates:**
- All above tests pass
- `swift build` succeeds
- `swiftlint --strict` clean

**Commit:** `feat: add WiredMemoryManager for programmatic wired memory control`

### Step 2.2: Integrate WiredMemoryManager into MLXService and RuntimeConfig

**Why:** Currently `RuntimeConfig.snapshot()` uses `ProcessInfo.processInfo.physicalMemory`
directly. Wired memory limits should influence KV cache budget and model loading decisions.

**Actions:**
1. Add `wiredMemoryManager: WiredMemoryManager?` parameter to `RuntimeConfig.snapshot()`
2. When `wiredMemoryManager?.currentLimit()` is set, use that value instead of `physicalMemory`
3. Update `MLXService` to create and inject `WiredMemoryManager`
4. Pass `WiredMemoryManager` through `ModelRuntime` → `MLXGenerationBackend`

**Test first:**
- Write `RuntimeConfigTests.testSnapshotUsesPhysicalMemoryWhenNoManager()` — existing behavior
- Write `RuntimeConfigTests.testSnapshotUsesWiredLimitWhenSet()` — wired limit takes precedence
- Write `RuntimeConfigTests.testSnapshotWithWiredLimitAffectsKVBits()` — auto policy under wired limit

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `feat: integrate WiredMemoryManager into RuntimeConfig and MLXService`

### Step 2.3: Add `--wired-limit` CLI flag and ServerConfig field

**Why:** Users should be able to set the wired memory limit from the CLI, replacing the
manual `sudo sysctl iogpu.wired_limit_mb=N` workflow documented in AGENTS.md.

**Actions:**
1. Add `localWiredLimitMB: Int?` field to `ServerConfig` with nil default
2. Add `--wired-limit <mb>` flag to `LLMServerCLI`
3. In `DetachedServerController`/`ServerLaunchCommandBuilder`, wire the flag through
4. When set, call `WiredMemoryManager.setWiredLimit(bytes: mb * 1024 * 1024)` at server startup
5. At server shutdown, call `WiredMemoryManager.release()`

**Test first:**
- Write `ServerConfigTests.testWiredLimitCodableRoundTrip()` — encode/decode with and without value
- Write `ServerConfigTests.testWiredLimitDefaultNil()` — default is nil
- Write `CLITests` case for `--wired-limit` flag parsing

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `feat: add --wired-limit CLI flag for programmatic wired memory control`

### Step 2.4: Update API.md with wired memory documentation

**Actions:**
1. Document the `--wired-limit` flag in API.md
2. Document `localWiredLimitMB` in the settings API
3. Note that it supersedes the manual `sudo sysctl` approach for macOS 15+

**Commit:** `docs: document --wired-limit flag and wired memory API`

---

## Phase 3: Sampling Parameter Enhancements

### Step 3.1: Verify presence/frequency penalty pass-through

**Why:** `GenerationParameters` and `RuntimeConfig.makeParameters()` already have
`presencePenalty` and `frequencyPenalty` fields, and mlx-swift-lm 2.30.6+ added
`presencePenalty`/`frequencyPenalty` to `GenerateParameters`. We need to verify the
pass-through works end-to-end.

**Actions:**
1. Verify `OpenAIModels.ChatCompletionRequest` has `presence_penalty` and `frequency_penalty` fields
2. Verify `AnthropicHandler` and `GeminiHandler` map these fields (Anthropic has `topK` but not penalties)
3. Verify `MLXService` maps request → `GenerationParameters` → `RuntimeConfig.makeParameters()`
4. Trace the full call chain: OpenAI request → handler → GenerationParameters → MLXGenerationEngine

**Test first:**
- Write `ModelTests.OpenAIModelsTests.testPresenceFrequencyPenaltyDecoding()` — request JSON with both penalties
- Write `ModelTests.OpenAIModelsTests.testPresenceFrequencyPenaltyDefaultNil()` — omission yields nil
- Write `InferenceTests.RuntimeConfigTests.testMakeParametersPassesPenalties()` — verify MakeParameters includes them

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `test: verify presence/frequency penalty passthrough (already wired)`

### Step 3.2: Expose min_p and top_k in Anthropic format

**Why:** Anthropic's API supports `top_k` but not `min_p`. Our internal `GenerationParameters`
supports both `minPOverride` and `topKOverride`. The Anthropic mapper should pass `top_k` through.

**Actions:**
1. Verify `AnthropicModels.MessagesRequest.topK` maps to `GenerationParameters.topKOverride`
2. Verify `AnthropicHandler` constructs `GenerationParameters` with `topKOverride`
3. Add `min_p` to `AnthropicModels.MessagesRequest` as a non-standard extension (x-min-p header or body field)

**Test first:**
- Write `ModelTests.AnthropicModelsTests.testTopKMapping()` — top_k in request maps correctly
- Write `ServerCoreTests.AnthropicHandlerTests.testTopKPassedToGenerationParameters()`

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `feat: verify top_k passthrough in Anthropic handler`

---

## Phase 4: Prompt Cache Improvements (LRU + System Prompt Caching)

### Step 4.1: Add LRUPromptCache to KVCacheStore

**Why:** mlx-lm 0.31.0 introduced `LRUPromptCache` for caching system prompts and user
messages for non-trimmable caches. Our `KVCacheStore` already has prefix caching but
doesn't have an LRU eviction strategy for prompt-level caching across different conversations.

**Actions:**
1. Add `promptCacheMaxEntries: Int` to `ServerConfig` (default: 10)
2. Add `LRUPromptCache` struct to `KVCacheStore.swift`:
   - Stores `[PromptCacheKey: Entry]` where key = hash of system prompt tokens
   - Evicts least-recently-used entries when count exceeds `promptCacheMaxEntries`
   - Tracks `lastAccess` timestamps for LRU ordering
3. Add `putPromptCache(modelName:promptHash:cache:tokens:)` method
4. Add `getPromptCache(modelName:promptHash:)` method
5. Add `evictPromptCacheIfNeeded()` private method

**Test first:**
- Write `KVCacheStoreTests.testLRUPromptCacheStoreAndGet()` — store and retrieve by hash
- Write `KVCacheStoreTests.testLRUPromptCacheEviction()` — exceeding max entries evicts LRU
- Write `KVCacheStoreTests.testLRUPromptCacheTouchUpdatesAccess()` — recent access prevents eviction
- Write `KVCacheStoreTests.testLRUPromptCacheDifferentModels()` — caches per model

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `feat: add LRU prompt cache to KVCacheStore`

### Step 4.2: Integrate system prompt caching into MLXGenerationEngine

**Why:** When a conversation starts with a system prompt that was recently used, we should
be able to skip re-prefilling those tokens. This requires detecting the system prompt boundary
and caching at that level.

**Actions:**
1. In `MLXGenerationEngine.prepareAndGenerate()`, after tokenizing the full prompt:
   - If `generation.cacheHint` is provided, compute a hash from the hint + model name
   - Look up prompt cache by hash via `KVCacheStore.getPromptCache()`
   - If found, use the cached KV state as the starting point instead of fresh cache
   - After generation, store the KV state (up to the system prompt boundary) as a prompt cache entry
2. Add `CacheHint` parameter to `prepareAndGenerate` that can be `"system"`, `"prefix"`, or a custom string

**Test first:**
- Write `MLXGenerationBackendTests.testCacheHintProducesConsistentHash()` — same hint, same model, same hash
- Write `KVCacheStoreTests.testPromptCacheRoundTrip()` — store and retrieve prompt cache
- Write `MLXGenerationBackendTests.testTwoPhasePrefillWithNonTrimmableCache()` — existing test still passes

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `feat: integrate system prompt caching into generation engine`

### Step 4.3: Expose cache statistics in diagnostics endpoint

**Why:** The `/v1/diagnostics/cache` endpoint should show prompt cache hits/misses alongside
the existing prefix cache stats.

**Actions:**
1. Add `promptCacheHits`, `promptCacheMisses` fields to `PrefixCacheStats`
2. Update `KVCacheStore` methods to increment these counters
3. Update `/v1/diagnostics/cache` handler to include prompt cache stats

**Test first:**
- Write `ModelTests.PrefixCacheStatsTests.testPromptCacheCounters()` — encode/decode
- Write `InferenceTests.KVCacheStoreTests.testPromptCacheCountersIncrement()`
- Write `ServerCoreTests.DiagnosticsHandlerTests.testCacheDiagnosticsIncludesPromptStats()`

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `feat: expose prompt cache statistics in diagnostics endpoint`

### Step 4.4: Update API.md with prompt cache documentation

**Commit:** `docs: document prompt cache API and diagnostics`

---

## Phase 5: Batched Inference Foundation

### Step 5.1: Add BatchedKVCache type

**Why:** mlx-swift-lm 3.31.x introduced batched RoPE offset overloads (`RoPE.easeAsOffsets`
in PR #178, `#212`). Continuous batching requires the ability to maintain multiple KV caches
with different offset positions and merge/split them. This step creates the types.

**Actions:**
1. Create `Sources/Inference/BatchedGeneration.swift`:
   ```swift
   public struct BatchedKVCacheSlot: Sendable {
       public let sessionId: String
       public let cache: [any KVCache]
       public let tokens: [Int]
       public let cacheOffset: Int
   }
   
   public struct BatchResult: Sendable {
       public let sessionId: String
       public let token: Int
       public let stopReason: GenerateStopReason?
   }
   ```
2. This is types only — no actual batched inference yet

**Test first:**
- Write `InferenceTests.BatchedGenerationTests.testBatchedKVCacheSlotCreation()`
- Write `InferenceTests.BatchedGenerationTests.testBatchResultEquality()`

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `feat: add BatchedKVCacheSlot and BatchResult types for batched inference`

### Step 5.2: Add RoPE offset helpers for batched inference

**Why:** mlx-swift-lm added batched RoPE offset APIs. We need utility functions that
can compute per-slot offset arrays for batched prefill/generation.

**Actions:**
1. Add `RoPEHelpers.swift` to `Sources/Inference/`:
   ```swift
   public enum RoPEHelpers {
       public static func offsetsForBatch(slots: [BatchedKVCacheSlot]) -> MLXArray { ... }
       public static func mergeTokens(slots: [BatchedKVCacheSlot], newTokens: [Int]) -> MLXArray { ... }
   }
   ```
2. Implement using the new array-offset RoPE overload from mlx-swift 0.30.3 (PR #305)

**Test first:**
- Write `InferenceTests.RoPEHelpersTests.testOffsetsForBatchProducesCorrectShape()`
- Write `InferenceTests.RoPEHelpersTests.testMergeTokensConcatenatesInOrder()`

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `feat: add RoPE offset helpers for batched inference`

### Step 5.3: Add batched generation scheduler

**Why:** Currently `MetalGate` serializes all GPU access. For batched inference, we need
a scheduler that can group requests into batches and process them together.

**Actions:**
1. Create `Sources/Inference/BatchScheduler.swift`:
   ```swift
   public actor BatchScheduler {
       private let maxBatchSize: Int
       private var pendingRequests: [BatchedKVCacheSlot] = []
       
       public func enqueue(slot: BatchedKVCacheSlot) async -> BatchedGenerationResult { ... }
       public func processBatch() async -> [BatchResult] { ... }
   }
   ```
2. This is a skeleton only — `processBatch` will be implemented in a future iteration

**Test first:**
- Write `InferenceTests.BatchSchedulerTests.testEnqueueAddsSlot()`
- Write `InferenceTests.BatchSchedulerTests.testMaxBatchSize()`

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `feat: add BatchScheduler skeleton for batched inference`

---

## Phase 6: Speculative Decoding Improvements

### Step 6.1: Verify speculative decoding integration with mlx-swift-lm 3.31.x

**Why:** mlx-swift-lm 3.31.3 added speculative decoding support (PR #173). Our codebase
already has draft model support in `GenerationParameters` and `MLXGenerationEngine`. We
need to verify it works with the new API and potentially switch to the native
`generateTokens(draftModel:numDraftTokens:)` API from mlx-swift-lm.

**Actions:**
1. Read the current speculative decoding code in `MLXGenerationEngine.prepareAndGenerate()`
   (lines 532-570) — it already calls `MLXLMCommon.generateTokens(draftModel:)`
2. Verify this matches the new `ChatSession` speculative decoding API
3. Check that `draftModelId`, `draftModelPath`, and `numDraftTokens` flow through correctly
4. Test with a small model pair locally if possible

**Test first:**
- Write `InferenceTests.MLXGenerationBackendTests.testDraftModelParametersPassed()` — verify GenerationParameters fields reach engine
- Write `ModelTests.OpenAIModelsTests.testDraftModelFieldsInRequest()` — JSON decoding of draft_model/num_draft_tokens

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `test: verify speculative decoding parameter passthrough with mlx-swift-lm 3.31`

---

## Phase 7: Model Support Updates

### Step 7.1: Verify new model architectures work with mlx-swift-lm 3.31.3

**Why:** mlx-swift-lm 3.31.x added support for Gemma 4, Qwen 3.5 (text, vision, MoE),
GLM-OCR, MiniMax, MiMo v2, Step 3.5, and others. Since we depend on `mlx-swift-lm` for
model loading, these should work automatically. But we need to verify our model discovery
and configuration pass-through handles them.

**Actions:**
1. Verify `ModelDiscovery` correctly discovers new model directories (it's path-based, so it should)
2. Verify `ServerConfig.kvCachePolicy` auto-detection works for new architectures
3. Verify `RuntimeConfig.snapshot()` produces appropriate settings for larger models (Gemma 4 27B, etc.)
4. Test that `HuggingFace` downloader works with new model repos

**Test first:**
- Write `InferenceTests.ModelDiscoveryTests.testDiscoversGemma4Directory()` — mock directory with config.json + tokenizer.json + .safetensors
- Write `InferenceTests.RuntimeConfigTests.testLargeModelKVSettings()` — verify >48GB RAM configs

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `test: verify model discovery and config for new architectures (gemma4, qwen3.5, etc.)`

### Step 7.2: Add tool calling format inference for new models

**Why:** mlx-swift-lm 3.31.x has tool calling support for Llama, Qwen 3.5, Mistral 3, and
Gemma 4. Our `MLXGenerationEngine` already uses `context.configuration.toolCallFormat`. We
need to make sure the format detection works for new models.

**Actions:**
1. Verify `toolCallFormat` is correctly read from model configs
2. Add fallback format inference in `MLXService` when `toolCallFormat` is nil
3. Map model name patterns to expected formats (e.g., `*qwen3*` → `.json`)

**Test first:**
- Write `InferenceTests.ToolCallFormatInferenceTests.testQwen35DetectsJsonFormat()`
- Write `InferenceTests.ToolCallFormatInferenceTests.testGemma4DetectsJsonFormat()`
- Write `InferenceTests.ToolCallFormatInferenceTests.testUnknownModelDefaultsToJson()`

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `feat: add tool call format inference for new model architectures`

---

## Phase 8: Thread Safety and Performance

### Step 8.1: Replace MetalGate serialization with wired memory scope

**Why:** With `withWiredLimit` from mlx-swift 0.30.6, we can potentially reduce MetalGate
serialization overhead by using wired memory to keep models resident, allowing overlaps in
prefill where the Metal context isn't the bottleneck.

**Actions:**
1. Keep `MetalGate` as-is for now (it's still needed for GPU serialization)
2. Add `WiredMemoryManager.withWiredLimit` wrapping around model loading/unloading
3. This ensures models loaded with `--expose` stay in wired memory and aren't paged out

**Test first:**
- Write `InferenceTests.MetalGateTests.testConcurrentAccessIsSerialized()` — existing test
- Write `InferenceTests.WiredMemoryManagerTests.testScopedWiredLimitDuringModelLoad()`

**Quality gates:**
- `swift build`, `swift test`, `swiftlint --strict`

**Commit:** `feat: wrap model loading in wired memory scope`

### Step 8.2: Add thread safety for eval operations

**Why:** mlx-swift 0.30.3 fixed race conditions in `clearCache` (#331) and
tracing/VJP (#338, #339). The `evalLock` held during `mlx_save_safetensors` (#379 in 0.31.3)
also prevents data races. Our `MetalGate` actor already serializes GPU access, but we should
verify the `eval()` calls in `MLXGenerationEngine` don't conflict.

**Actions:**
1. Audit all `eval()` calls in `MLXGenerationEngine.prepareAndGenerate()` for thread safety
2. Ensure `CacheBox` crossing actor boundaries is safe (it's already `@unchecked Sendable`)
3. Verify `LogprobSideChannel` is thread-safe (it uses `NSLock`)

**Test first:**
- Review and document thread safety guarantees — no code changes needed if current approach is sound
- Write `InferenceTests.MLXGenerationBackendTests.testConcurrentLogprobChannelAccess()` — verify thread safety

**Commit:** `docs: document thread safety model for inference pipeline`

---

## Phase 9: Documentation and Final Verification

### Step 9.1: Update API.md

**Actions:**
1. Document new `--wired-limit` CLI flag
2. Document `local_wired_limit_mb` settings field
3. Document `presence_penalty` and `frequency_penalty` in all API formats
4. Document `min_p` and `top_k` request fields
5. Document prompt cache diagnostics endpoint additions
6. Update version compatibility matrix

**Commit:** `docs: update API.md with all new features and parameters`

### Step 9.2: Update AGENTS.md

**Actions:**
1. Update common commands section with `--wired-limit` flag
2. Document new dependency on upstream `ml-explore/mlx-swift` 0.31.3 (no longer using fork)
3. Add notes about batched inference preparation (types only, not yet production)

**Commit:** `docs: update AGENTS.md with mlx-swift 0.31 dependency and new features`

### Step 9.3: Full regression and periphery scan

**Actions:**
1. Run `swift build` — zero errors
2. Run `swift test` — zero failures
3. Run `swiftlint --strict` — zero errors
4. Run `swiftformat --lint .` — zero formatting issues
5. Run `periphery scan` — review warnings, fix any new unused code
6. Run `Scripts/xcode-mlx.sh build` — verify Xcode build succeeds

**Commit:** (no code changes expected; if fixes needed, commit each individually)

### Step 9.4: Tag release

**Actions:**
1. Tag the release commit with the new version
2. Verify the `llmserverplus serve` command starts and serves requests
3. Verify the `LLMServerPlusUI.app` launches and connects to the server

---

## Risk Assessment

| Risk | Mitigation |
|------|-----------|
| mlx-swift 0.31.3 API breaking changes | Phase 1 is specifically designed to find and fix these; QuantizationMode is the known breakage |
| Quantization API breaking existing quant KV cache code | Step 1.3 specifically tests this; `.affine` mode is backward-compatible |
| Wired memory API only works on macOS 15+ | Runtime guard: fall back to `physicalMemory` on older macOS |
| Batched inference incomplete in Phase 5 | Types-only, no production code paths — BatchScheduler is a skeleton |
| Package resolution conflicts | Step 1.2 verifies resolution; `swift package update` catches conflicts early |
| New model architectures fail model discovery | Step 7.1 tests discovery for new formats; discovery is path-based so minimal risk |

## Dependency Update Order

1. **mlx-swift**: First (Phase 1) — foundational, everything else depends on it
2. **Wired memory**: Second (Phase 2) — depends on mlx-swift 0.31.x APIs
3. **Sampling params**: Third (Phase 3) — no dependency changes, just verification
4. **Prompt cache**: Fourth (Phase 4) — uses existing KV cache infrastructure
5. **Batch types**: Fifth (Phase 5) — types only, no production impact
6. **Speculative decoding**: Sixth (Phase 6) — verification only
7. **Model support**: Seventh (Phase 7) — verification only
8. **Thread safety**: Eighth (Phase 8) — audit and documentation
9. **Documentation**: Ninth (Phase 9) — final pass
