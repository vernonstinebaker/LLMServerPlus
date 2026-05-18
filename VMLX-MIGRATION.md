# VMLX Migration Plan

> Migrate from `ml-explore/mlx-swift` + `ml-explore/mlx-swift-lm` to `osaurus-ai/vmlx-swift-lm`.
> Target branch: `feat/vmlx-swift-lm`. Production branch `main` remains untouched until final validation.

## Why

The vmlx-swift-lm fork provides (measured on M4 Max 128 GB):

| Feature | Upstream | vmlx fork |
|---|---|---|
| MoE/MLA/hybrid SSM decode | baseline | **2-4× faster** |
| Continuous batching | slot-based single-stream | `BatchEngine` — true GPU batching |
| KV cache tiers | in-memory only | L1 paged + L2 SQLite disk + SSM companion |
| KV compression | none | TurboQuant ~5× |
| Speculative decoding | classic AR only | DFlash + DDTree + AR |
| Model coverage | upstream set | +Gemma4, +MistralSmall4, +Qwen3.5/3.6VL, +DeepSeekV4, +NemotronH, +Hy3, +ZAYA |

## Phases

Each phase follows the same cycle:
1. Write/add tests first (TDD)
2. Implement the change
3. `swift build` — must compile with zero errors
4. `swift test` — all tests pass (new + existing)
5. `swiftlint --strict` — zero errors
6. `swiftformat --lint .` — zero issues
7. Commit with message format: `phase(N): <description>`

---

### Phase 0 — Baseline Verification

**Goal:** Confirm the current `main` is healthy so we can detect regressions.

**Steps:**

```bash
git checkout main
swift build 2>&1 | tail -20
swift test 2>&1 | tail -20
```

Verify:
- Build succeeds with zero errors
- All tests pass
- Note the number of test cases passed for later comparison

**Also:** Run lint to establish baseline:
```bash
swiftlint --strict 2>&1 | tail -20
swiftformat --lint . 2>&1 | tail -20
```

If anything is broken, fix it on `main` first, then re-tag `pre-vmlx`.

**Then switch back:**
```bash
git checkout feat/vmlx-swift-lm
```

**Phase 0 deliverable:** A known-good baseline. Commit message: `phase(0): baseline verification — all tests pass on pre-vmlx`

---

### Phase 1 — Dependency Swap (no behavioral changes)

**Goal:** Point Package.swift at vmlx-swift-lm and its companion forks. Zero code changes in source files. The build must pass with the same test results.

**1a. Write tests: dependency availability**

Add small behavioral tests that exercise vmlx-specific API defaults and cache configuration wiring. This proves the fork is actually linked and exposes the expected runtime surface, instead of relying on compile-only tautologies.

File: `Tests/InferenceTests/VMLXSmokeTests.swift`

Current coverage should include checks like:

- `GenerateParameters()` exposes expected vmlx defaults such as `enableCompiledBatchDecode`, `compiledBatchBuckets`, `kvMode`, and `draftStrategy`
- `CacheCoordinatorConfig.resolveKVPolicy(...)` applies vmlx default KV policy resolution
- `PagedCacheManager` and `CacheCoordinator` reflect configured block sizing and cache wiring

**1b. Update Package.swift**

Replace MLX dependencies and fork URLs:

```swift
dependencies: [
    // REMOVE these two:
    // .package(url: "https://github.com/ml-explore/mlx-swift", from: "0.31.3"),
    // .package(url: "https://github.com/ml-explore/mlx-swift-lm", from: "3.31.3"),

    // ADD these (vmlx fork + its companion forks):
    .package(url: "https://github.com/osaurus-ai/mlx-swift", revision: "0a56f9041d56b4b8161f67a6cbd540ae66efc9fd"),
    .package(url: "https://github.com/osaurus-ai/vmlx-swift-lm", branch: "main"),

    // REPLACE huggingface forks with osaurus forks (avoids SwiftPM identity conflict):
    .package(url: "https://github.com/osaurus-ai/Jinja.git", from: "2.0.0"),
    .package(url: "https://github.com/osaurus-ai/swift-transformers", revision: "087a66b17e482220b94909c5cf98688383ae481a"),

    // REMAIN unchanged:
    .package(url: "https://github.com/apple/swift-nio.git", from: "2.98.0"),
    .package(url: "https://github.com/huggingface/swift-huggingface", from: "0.9.0"),
    .package(url: "https://github.com/modelcontextprotocol/swift-sdk", from: "0.12.0"),
    .package(url: "https://github.com/SimplyDanny/SwiftLintPlugins", from: "0.63.2"),
    .package(url: "https://github.com/nicklockwood/SwiftFormat", from: "0.61.0"),
],
```

Update target dependency references — the product names (`MLX`, `MLXLLM`, `MLXVLM`, `MLXLMCommon`, `MLXHuggingFace`) remain the same, only the source package URL changes:

```swift
.target(
    name: "Inference",
    dependencies: [
        "LLMServerModels",
        .product(name: "MCP", package: "swift-sdk"),
        // These now resolve from vmlx-swift-lm (which transitively brings osaurus-ai/mlx-swift):
        .product(name: "MLX", package: "mlx-swift"),          // from osaurus-ai/mlx-swift via vmlx-swift-lm
        .product(name: "MLXLLM", package: "vmlx-swift-lm"),
        .product(name: "MLXVLM", package: "vmlx-swift-lm"),
        .product(name: "MLXLMCommon", package: "vmlx-swift-lm"),
        .product(name: "MLXHuggingFace", package: "vmlx-swift-lm"),
        .product(name: "HuggingFace", package: "swift-huggingface"),
        // These now resolve from osaurus forks:
        .product(name: "Tokenizers", package: "swift-transformers"),
        .product(name: "Jinja", package: "jinja"),
    ],
),
```

For `LLMServerPlus` target — note that `MLX` is now available transitively through `Inference`, so remove the explicit MLX product dependency:

```swift
.target(
    name: "LLMServerPlus",
    dependencies: [
        "LLMServerCLI",
        "LLMServerModels",
        "Inference",
        "Providers",
        "ServerCore",
        // REMOVED: .product(name: "MLX", package: "mlx-swift"),
        // MLX is available via transitive dependency on Inference
    ],
),
```

> **Important:** Swift 6.2 allows using modules from transitive dependencies. If the build fails with "no such module 'MLX'", add `osaurus-ai/mlx-swift` as an explicit root dependency and re-add `.product(name: "MLX", package: "mlx-swift")` to LLMServerPlus.

> **Important:** If `vmlx-swift-lm` is checked out in SwiftPM `edited` state, `Package.resolved` may not gain a normal `vmlx-swift-lm` pin until the edit is removed. In that state, treat `.build/workspace-state.json` as the source of truth for the active revision.

**1c. Build and test**

```bash
swift package resolve
swift build 2>&1 | tail -30
swift test 2>&1 | tail -30
```

Expected: build succeeds, all Phase 0 tests pass, and the new behavioral VMLX tests pass.

**1d. Lint**

```bash
swiftlint --strict
swiftformat --lint .
```

**Phase 1 deliverable:** Same behavior, different dependency URLs. Commit: `phase(1): swap mlx-swift* to vmlx-swift-lm fork`

---

### Phase 2 — Adopt vmlx Multi-Tier KV Cache

**Goal:** Replace `KVCacheStore` + `CacheDiskCoordinator` + `CacheBox` with vmlx's built-in `CacheCoordinator` and multi-tier cache.

**Files to remove:**
- `Sources/Inference/KVCacheStore.swift` (~422 lines)
- `Sources/Inference/CacheBox.swift` (~9 lines)

**Files to modify:**
- `Sources/Inference/MLXGenerationBackend.swift` — switch from `kvCacheStore` to vmlx `CacheCoordinator`
- `Sources/Inference/GenerationTypes.swift` — update `PrefixCacheStats` if needed
- `Tests/InferenceTests/KVCacheStoreTests.swift` — rewrite as vmlx cache tests

**2a. Write tests first: vmlx cache behavior**

File: `Tests/InferenceTests/VMLXCacheTests.swift`

Test cases:
1. `cacheHitAfterPut` — store a cache, retrieve it, verify non-nil
2. `cacheMissOnDifferentKey` — store under key A, retrieve key B → nil
3. `cacheEviction` — exceed budget, verify oldest evicted
4. `diskPersistenceRoundtrip` — store with disk persistence, reload, verify state
5. `prefixCacheHit` — store and retrieve prefix cache by hash
6. `prefixCacheMissDifferentHash` — wrong hash returns nil
7. `ssmCompanion` — hybrid model cache stores SSM state alongside KV
8. `cacheKeyScoping` — different modelName for same key returns nil

Use vmlx's `CacheCoordinator` API directly. Reference the vmlx docs at `docs/BatchEngine/KV-SIZING-CONTRACT.md` for the exact API surface.

```swift
import Testing
import MLX
@preconcurrency import MLXLMCommon

struct VMLXCacheTests {
    @Test("cache hit after put")
    func cacheHitAfterPut() async {
        let config = CacheCoordinatorConfig(...)
        let coord = await CacheCoordinator(config: config)
        // ... store and retrieve
    }
}
```

**2b. Replace KVCacheStore with CacheCoordinator in MLXGenerationBackend**

The `MLXGenerationBackend` actor currently holds:
```swift
private var kvCacheStore: KVCacheStore
```

Replace with:
```swift
private var cacheCoordinator: CacheCoordinator
```

Changes needed in `MLXGenerationBackend`:
- `init(...)` — construct `CacheCoordinator` instead of `KVCacheStore`
- `runGeneration(...)` — replace `kvCacheStore.getCache(...)` / `.putCache(...)` / `.getPrefixCache(...)` / `.putPrefixCache(...)` with `cacheCoordinator` equivalents
- `invalidateSession(...)` → `cacheCoordinator.evict(sessionId:)`
- `invalidateCaches(...)` → `cacheCoordinator.evict(modelName:prefixHash:)`
- `buildPrefixCache(...)` — warmup still needed, but storage changes
- `prefixCacheStats()` — adapt to `CacheCoordinator.stats`
- `scheduleIdleEviction(...)` — stays the same (model lifecycle, not KV cache)

The vmlx `CacheCoordinator` expects to be configured once per `ModelContainer`:

```swift
await container.enableCachingAsync()  // auto-detect hybrid models
// or manually:
container.enableCaching(config: CacheCoordinatorConfig(
    pagedBlockSize: 64,
    maxCacheBlocks: 1000,
    diskCacheDir: URL(filePath: "/path/to/cache"),
    diskCacheMaxGB: 10.0
))
```

This means we need access to the `ModelContainer` before setting up caching. The coordinator should be created after model loading in `loadContainer(modelPath:name:)`.

**2c. Implement and migrate**

The critical path through `runGeneration` uses these KV cache operations:

| Current (KVCacheStore) | New (CacheCoordinator) |
|---|---|
| `kvCacheStore.getCache(sessionId:modelName:)` | `cacheCoordinator.restore(session:sessionId)` |
| `kvCacheStore.putCache(sessionId:cache:tokens:modelName:)` | `cacheCoordinator.save(session:sessionId, cache:cache, tokens:tokens)` |
| `kvCacheStore.getPrefixCache(modelName:hash:)` | `cacheCoordinator.restore(prefix:hash)` |
| `kvCacheStore.putPrefixCache(cache:tokens:modelName:hash:)` | `cacheCoordinator.save(prefix:hash, cache:cache, tokens:tokens)` |
| `kvCacheStore.ensureBudget(...)` | Automatic (CacheCoordinator manages this internally) |
| `kvCacheStore.invalidate(sessionId:)` | `cacheCoordinator.evict(session:sessionId)` |
| `kvCacheStore.invalidateModel(modelName:)` | `cacheCoordinator.evict(model:modelName)` |
| `kvCacheStore.invalidatePrefixCache(modelName:hash:)` | `cacheCoordinator.evict(prefix:hash)` |

**2d. Remove old files**

After `MLXGenerationBackend` no longer references `KVCacheStore`, `CacheDiskCoordinator`, or `CacheBox`:
```bash
git rm Sources/Inference/KVCacheStore.swift
git rm Sources/Inference/CacheBox.swift
```

**2e. Build and test**

```bash
swift build 2>&1 | tail -30
swift test 2>&1 | tail -30
```

Verify all existing cache tests still pass (rewritten for new API). Remove old tests that are no longer applicable.

**2f. Lint**

**Phase 2 deliverable:** KV cache backed by vmlx multi-tier system. ~430 lines removed. Commit: `phase(2): adopt vmlx CacheCoordinator for multi-tier KV cache`

---

### Phase 3 — Adopt vmlx BatchEngine for Concurrent Request Handling

**Goal:** Replace the custom priority-queue + slot scheduler (`ModelRuntime`) with vmlx's `BatchEngine`. This is the most impactful phase — true GPU-level continuous batching vs. OS-level slot concurrency.

**Files to modify:**
- `Sources/Inference/ModelRuntime.swift` — rewrite scheduling to use `BatchEngine`
- `Sources/Inference/MLXGenerationBackend.swift` — expose `BatchEngine` from `ModelContainer`
- `Sources/Inference/GenerationTypes.swift` — may need to adapt `GenerationBackend` protocol
- `Sources/Inference/MLXService.swift` — minimal (if `ModelRuntimeServing` protocol changes)

**Files to remove:**
- `Sources/Inference/MetalGate.swift` — BatchEngine manages GPU dispatch internally
- `Sources/Inference/GenerationTypes.swift` — remove `GenerationSlot`, `GenerationScheduler` (these are replaced by BatchEngine internals)

**3a. Understand the vmlx BatchEngine API**

From the vmlx docs:

```swift
let engine = await container.makeBatchEngine(maxBatchSize: 8)
let stream1 = await engine.generate(input: input1, parameters: params)
let stream2 = await engine.generate(input: input2, parameters: params)
for await gen in stream1 { print(gen.text, terminator: "") }
```

Key characteristics:
- `maxBatchSize` concurrent slots (256 max)
- Per-slot independent `temperature`, `topP`, `maxTokens`
- Per-slot image-mask isolation
- SSM-state merge for hybrid models
- Request cancellation support
- Memory management built-in

**3b. Write tests first: BatchEngine integration**

File: `Tests/InferenceTests/VMLXBatchingTests.swift`

Test cases:
1. `singleRequest` — basic generate through BatchEngine produces tokens
2. `twoConcurrentRequests` — both streams produce output
3. `requestCancellation` — cancel one of two concurrent streams, other unaffected
4. `perSlotParameters` — different temperature/topP per slot
5. `maximumBatchSize` — fill all slots, verify all complete
6. `batchEngineLifecycle` — create, use, release

These tests will need a real ModelContainer or a mock. Use the `IntegrationTestHelpers` from the vmlx package if available, or set up a minimal inline mock.

**3c. Adapt GenerationBackend protocol**

Current protocol:
```swift
public protocol GenerationBackend: Sendable {
    func generate(...) -> AsyncThrowingStream<ModelRuntimeEvent, Error>
    func unloadModel(name: String) async
    func unloadAllModels(except name: String?) async
    func preloadModel(at path: String, name: String) async throws
    func invalidateSession(id: String) async
    func prefixCacheStats() async -> PrefixCacheStats
}
```

The `generate` method currently returns a single stream per invocation. With `BatchEngine`, multiple concurrent streams share the same engine. The backend needs to:

```swift
public protocol GenerationBackend: Sendable {
    func generate(
        requestId: String,
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error>
    // ... rest unchanged
}
```

The internal implementation changes from:
```
load container → prefill → decode → return stream (one at a time)
```
to:
```
load container → create BatchEngine → engine.generate(...) → return stream
```

In `MLXGenerationBackend`, after loading a model container, create a `BatchEngine` from it (or lazily on first use) and route all `generate` calls through it. The engine handles concurrent request dispatching internally.

**3d. Simplify ModelRuntime**

The `ModelRuntime` actor currently does:
- Priority queue management
- Slot counting
- Ephemeral session ID generation
- Request dispatch to GenerationBackend

With `BatchEngine` handling concurrency internally, `ModelRuntime` simplifies to:

```swift
public actor ModelRuntime {
    private let generationBackend: any GenerationBackend
    private let maxQueueDepth: Int

    public func streamEventsWithTools(...) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        // Direct pass-through to generationBackend.generate()
        // No slot management needed — BatchEngine handles concurrency
    }
}
```

Remove:
- `activeSlots` dictionary
- `pendingRequests` queue
- `maxConcurrentSlots` (BatchEngine controls this via `maxBatchSize`)
- `dispatchSlot()` method — no longer needed
- `slotDidFinish()` — no longer needed
- `promoteNextPending()` — no longer needed
- `cancelAllGenerations()` — delegates to `BatchEngine.cancelAll()`
- `GenerationSlot` struct
- `SchedulerError.queueFull` — BatchEngine returns error directly

The `respondWithToolsAndUsage` and `respondWithTools` methods remain identical — they consume the stream the same way.

**3e. Implement and test**

1. Update `MLXGenerationBackend` to create and manage a `BatchEngine` per loaded model
2. Simplify `ModelRuntime` to remove slot management
3. Remove `MetalGate` (BatchEngine handles GPU serialization internally)
4. Build, run tests

```bash
swift build 2>&1 | tail -30
swift test 2>&1 | tail -30
```

**3f. Lint**

**Phase 3 deliverable:** True GPU continuous batching via vmlx BatchEngine. ~350 lines removed. Commit: `phase(3): adopt vmlx BatchEngine for continuous GPU-level batching`

---

### Phase 4 — Speculative Decoding Enhancement

**Goal:** Upgrade from vanilla autoregressive drafting to vmlx's DFlash and DDTree strategies.

**4a. Write tests: speculative decoding byte-identity**

File: `Tests/InferenceTests/VMLXSpeculativeDecodingTests.swift`

Test cases:
1. `dflashByteIdentity` — DFlash output matches greedy AR at temperature 0
2. `ddtreeByteIdentity` — DDTree output matches greedy AR at temperature 0
3. `draftStrategyParameter` — `GenerateParameters.draftStrategy` is respected
4. `fallbackToAR` — when no drafter path specified, classic AR is used

**4b. Update GenerationParameters**

Add `draftStrategy` field (replacing the current `draftModelId`/`draftModelPath` approach):

```swift
public struct GenerationParameters: Sendable {
    // ... existing fields ...
    public let draftStrategy: DraftStrategy?
}

public enum DraftStrategy: Sendable {
    case dflash(drafterPath: String, blockSize: Int)
    case ddtree(drafterPath: String, branchingBudget: Int, blockSize: Int)
    case autoregressive(drafterPath: String)
}
```

Keep backward compatibility: if `draftStrategy` is nil but `draftModelPath` is set, default to classic AR.

**4c. Update MLXGenerationEngine**

Current path (upstream API):
```swift
MLXLMCommon.generateTokens(
    input: fullLMInput, cache: nil, parameters: parameters,
    context: capturedContextWithEOS,
    draftModel: draftContext.model, numDraftTokens: capturedNumDraftTokens
)
```

New path (vmlx API):
```swift
parameters.draftStrategy = .dflash(drafterPath: draftPath, blockSize: 16)
// Then use standard generate path — vmlx reads draftStrategy from parameters
```

The `generateTokens` call is replaced by vmlx's enhanced version which reads `parameters.draftStrategy` and dispatches to the appropriate spec-decode strategy.

**4d. Implement and test**

**4e. Lint**

**Phase 4 deliverable:** DFlash + DDTree speculative decoding. Commit: `phase(4): add DFlash and DDTree speculative decoding`

---

### Phase 5 — StreamAccumulator & Token Processing Cleanup

**Goal:** Evaluate whether vmlx's built-in tool call parsers (14 parsers) and reasoning parsers (4 parsers) can simplify or replace any of `StreamAccumulator`'s functionality.

**Assessment criteria:**
- vmlx's parsers are model-specific (keyed by JANG capability stamps)
- LLMServerPlus's parsers are generic (works with any model)
- If the project primarily serves JANG-tagged models, vmlx's parsers could replace the custom tool call processor
- If the project serves arbitrary models, keep the custom parsers

**If JANG/OSAURUS models are the primary target:**
- Replace `ToolCallProcessor` in `StreamAccumulator` with vmlx's `ToolCallProcessor` (which is byte-identical according to the fork readme)
- Replace `ReasoningDetection` with vmlx's built-in reasoning parser
- Simplify `StreamAccumulator.Iterator` by removing the custom parsing loops

**Otherwise:**
- Keep existing `StreamAccumulator` as-is
- Mark as "low priority for migration"

**Phase 5 deliverable:** Either cleaner token processing or a documented decision to defer. Commit: `phase(5): adopt vmlx tool/reasoning parsers` or `phase(5): defer StreamAccumulator migration — generic model support needed`

---

### Phase 6 — Final Verification & Cleanup

**Goal:** Full validation before merging to `main`.

**6a. Full test suite**
```bash
swift test 2>&1
```
All tests must pass. Compare count with Phase 0 baseline — zero regressions.

**6b. Lint and format**
```bash
swiftlint --strict 2>&1
swiftformat --lint . 2>&1
```

**6c. Static analysis**
```bash
periphery scan 2>&1 | tail -30
```
Review warnings. Fix any new unused code from removed files.

**6d. Benchmark comparison**

With a real model (e.g., Qwen 3.5-35B-A3B or Gemma 4):

Stand-alone test instance (separate from production):
```bash
LLMSERVERPLUS_CONFIG_DIR=/tmp/vmlx-test swift run llmserverplus serve \
  --port 5802 \
  --models-dir /Volumes/EnvoyUltra/models
```

Test with a benchmark script or curl:
```bash
# Time to first token and decode speed
time curl -X POST http://127.0.0.1:5802/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"model": "Qwen3.5-35B-A3B-4bit", "messages": [{"role": "user", "content": "Write a 500-word essay on machine learning."}], "max_tokens": 512, "stream": false}'
```

Compare with the pre-vmlx baseline (run on same hardware):
```bash
# (Run the same test against production on port 5801)
```

**6e. Documentation updates**

Check `API.md` and `README.md`:
- Update dependency URLs if documented
- Note new CLI flags (e.g., `--draft-strategy`, `--batch-size`)
- Remove references to removed flags if any

**6f. Merge preparation**

```bash
git checkout main
git merge feat/vmlx-swift-lm
```

**Phase 6 deliverable:** Fully validated migration merged to `main`. Commit: `phase(6): final verification and cleanup`

---

## Testing Strategy

### Isolated Test Instance

During development, use a separate config directory and port to avoid disrupting any running production server:

```bash
# Development instance (phase 3+ for live testing)
LLMSERVERPLUS_CONFIG_DIR=/tmp/vmlx-test swift run llmserverplus serve \
  --port 5802 \
  --models-dir /Volumes/EnvoyUltra/models

# Production remains untouched on port 5801
```

### Test File Inventory

| File | Phase | Tests |
|---|---|---|
| `Tests/InferenceTests/VMLXSmokeTests.swift` | 1 | Compile-time fork verification |
| `Tests/InferenceTests/VMLXCacheTests.swift` | 2 | Cache hit/miss, persistence, eviction, SSM companion |
| `Tests/InferenceTests/VMLXBatchingTests.swift` | 3 | Concurrent requests, cancellation, per-slot params |
| `Tests/InferenceTests/VMLXSpeculativeDecodingTests.swift` | 4 | DFlash/DDTree byte-identity |
| `Tests/InferenceTests/*` (existing) | All | Must continue to pass unchanged |

### Guarding MLX Runtime Tests

Existing tests that require a real MLX runtime use:
```swift
private var hasMLXRuntime: Bool {
    ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"
}
```

Keep this pattern for any Phase 2-4 tests that exercise actual model inference. Unit-level tests (cache logic, scheduling logic) should not require a real model.

---

## Rollout Plan

1. **Branch:** All work on `feat/vmlx-swift-lm`
2. **Development testing:** `swift test` (unit tests) + isolated instance on port 5802 (integration)
3. **Staging:** If available, deploy the branch to a staging machine
4. **Production:** Merge to `main` only after Phase 6 passes. The production server restart will pick up the new binary on next deploy.

---

## Files to Create

| File | Phase |
|---|---|
| `VMLX-MIGRATION.md` | (this file) |
| `Tests/InferenceTests/VMLXSmokeTests.swift` | 1 |
| `Tests/InferenceTests/VMLXCacheTests.swift` | 2 |
| `Tests/InferenceTests/VMLXBatchingTests.swift` | 3 |
| `Tests/InferenceTests/VMLXSpeculativeDecodingTests.swift` | 4 |

## Files to Remove

| File | Phase | Reason |
|---|---|---|
| `Sources/Inference/KVCacheStore.swift` | 2 | Replaced by vmlx CacheCoordinator |
| `Sources/Inference/CacheBox.swift` | 2 | Replaced by vmlx cache internals |
| `Sources/Inference/MetalGate.swift` | 3 | Replaced by BatchEngine GPU management |

## Files to Modify

| File | Phase | Change |
|---|---|---|
| `Package.swift` | 1 | Swap dependency URLs |
| `Sources/Inference/MLXGenerationBackend.swift` | 2, 3 | CacheCoordinator + BatchEngine |
| `Sources/Inference/ModelRuntime.swift` | 3 | Remove slot management |
| `Sources/Inference/MLXGenerationEngine.swift` | 4 | Speculative decoding strategies |
| `Sources/Inference/GenerationTypes.swift` | 3, 4 | BatchEngine types + DraftStrategy |
| `Sources/Inference/MLXService.swift` | 3 | Minor — if GenerationParameters changes |
| `Sources/Inference/StreamAccumulator.swift` | 5 | Optional parser replacement |
| `Sources/Inference/ReasoningDetection.swift` | 5 | Optional — defer |
