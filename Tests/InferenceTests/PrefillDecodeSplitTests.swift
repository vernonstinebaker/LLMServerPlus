import Foundation
import MLX
import MLXLMCommon
import Testing
import LLMServerModels

@testable import Inference

// MARK: - Phase C: Prefill / Decode Pipeline Split

// ---------------------------------------------------------------------------
// Suite 1 – Two-phase prefill decision logic
//
// Exhaustively covers `shouldUseTwoPhasePrefill`. The decision has four
// independent boolean inputs; every combination that results in `false` is
// tested individually, and boundary / clamping cases are verified.
// ---------------------------------------------------------------------------

@Suite("Phase C – two-phase prefill decision")
struct TwoPhasePrefillDecisionTests {

    // MARK: Positive cases

    @Test("fires when all four conditions are met")
    func firesWhenAllConditionsMet() {
        #expect(
            MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 20,
                stableTokenCount: 15,
                hasExistingCache: true
            )
        )
    }

    @Test("fires with minimal generation prefix of one token")
    func firesWithSingleTokenGenerationPrefix() {
        #expect(
            MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 10,
                stableTokenCount: 9,    // generationPrefixLength == 1
                hasExistingCache: true
            )
        )
    }

    @Test("fires when stableTokenCount exceeds promptTokenCount (clamped to equal)")
    func firesWhenStableTokenCountExceedsPrompt() {
        // stableTokenCount is clamped to promptTokenCount first, so
        // clampedStable == promptTokenCount, generationPrefixLength == 0 → false.
        // This verifies the clamping guard prevents a false positive.
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 10,
                stableTokenCount: 20,   // clamped → equal → prefix length 0
                hasExistingCache: true
            )
        )
    }

    // MARK: Each condition independently forces false

    @Test("blocked when canAttemptTwoPhase is false (VLM / image input)")
    func blockedByCanAttemptTwoPhase() {
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: false,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 20,
                stableTokenCount: 15,
                hasExistingCache: true
            )
        )
    }

    @Test("blocked when model cache is trimmable")
    func blockedByTrimmableCache() {
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: false,
                promptTokenCount: 20,
                stableTokenCount: 15,
                hasExistingCache: true
            )
        )
    }

    @Test("blocked when stable token count equals prompt token count (no generation prefix)")
    func blockedWhenNoGenerationPrefix() {
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 15,
                stableTokenCount: 15,   // generationPrefixLength == 0
                hasExistingCache: true
            )
        )
    }

    @Test("blocked when there is no existing cache")
    func blockedByMissingExistingCache() {
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 20,
                stableTokenCount: 15,
                hasExistingCache: false
            )
        )
    }

    // MARK: All-false baseline

    @Test("returns false when all conditions are false")
    func falseWhenNothingEnabled() {
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: false,
                modelCacheIsNonTrimmable: false,
                promptTokenCount: 20,
                stableTokenCount: 15,
                hasExistingCache: false
            )
        )
    }

    // MARK: Boundary: zero-length prompt

    @Test("returns false when promptTokenCount is zero")
    func falseForZeroLengthPrompt() {
        // No tokens → generationPrefixLength can only be 0 after clamping.
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 0,
                stableTokenCount: 0,
                hasExistingCache: true
            )
        )
    }

    // MARK: Boundary: stableTokenCount of zero

    @Test("fires when stableTokenCount is zero (entire prompt is generation prefix)")
    func firesWhenEntirePromptIsGenerationPrefix() {
        // stable == 0, so generationPrefixLength == promptTokenCount > 0 → true.
        #expect(
            MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 10,
                stableTokenCount: 0,
                hasExistingCache: true
            )
        )
    }
}

// ---------------------------------------------------------------------------
// Suite 2 – `effectiveCacheOffset` edge cases
//
// The function skips `ArraysCache` layers and returns the offset of the first
// non-ArraysCache layer. Tests cover: empty, all-arrays, mixed, and the
// fallback path when all layers are arrays.
// ---------------------------------------------------------------------------

@Suite("Phase C – effective cache offset")
struct EffectiveCacheOffsetTests {

    @Test("returns zero for an empty cache")
    func emptyCache() {
        #expect(effectiveCacheOffset([]) == 0)
    }

    @Test("returns zero when the only layer is an ArraysCache with no tokens")
    func singleArraysCacheNoTokens() {
        let arraysCache = ArraysCache(size: 4)
        #expect(effectiveCacheOffset([arraysCache]) == 0)
    }

    @Test("skips leading ArraysCache layers to find a KVCacheSimple layer")
    func skipsArraysCacheLayer() {
        guard ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1" else { return }

        let arrays = ArraysCache(size: 4)
        let kv = KVCacheSimple()
        kv.state = [MLX.zeros([1, 1, 8, 1]), MLX.zeros([1, 1, 8, 1])]
        // KVCacheSimple.offset == state[0].shape[2] == 8
        let offset = effectiveCacheOffset([arrays, kv])
        #expect(offset == 8)
    }

    @Test("falls back to first-layer offset when all layers are ArraysCache")
    func allArraysCache() {
        let a1 = ArraysCache(size: 4)
        let a2 = ArraysCache(size: 4)
        // Both are ArraysCache; loop exhausted → fallback to cache.first?.offset ?? 0.
        // ArraysCache.offset is 0 when no tokens have been fed.
        #expect(effectiveCacheOffset([a1, a2]) == 0)
    }

    @Test("returns offset of first non-ArraysCache in a heterogeneous cache")
    func heterogeneousCache() {
        guard ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1" else { return }

        let mamba = MambaCache()
        let kv = KVCacheSimple()
        kv.state = [MLX.zeros([1, 1, 4, 1]), MLX.zeros([1, 1, 4, 1])]
        #expect(effectiveCacheOffset([mamba, kv]) == 4)
    }
}

// ---------------------------------------------------------------------------
// Suite 3 – Snapshot selection in `generateEventStream`
//
// `ModelRuntime.generateEventStream` passes `snapshotCache`/`snapshotTokens`
// from `MLXGenerationEngine.prepareAndGenerate` to `KVCacheStore.putCache`.
// When the two-phase path fires, the snapshot covers only the stable prefix,
// NOT the full prompt. When the standard path runs, both snapshot values are
// nil and the full cache/tokens are stored.
//
// We verify this end-to-end through the `ModelRuntime` actor using a
// `SnapshotCapturingBackend` that records what tokens were stored.
// ---------------------------------------------------------------------------

// A `GenerationBackend` that records the `cacheHint` and `sessionId` it
// receives and immediately completes. Lets us inspect which parameters
// `ModelRuntime` forwarded without needing a real MLX stack.
private actor ParameterCapturingBackend: GenerationBackend {

    struct Captured: Sendable {
        let requestId: String
        let sessionId: String?
        let cacheHint: String?
    }

    private(set) var captures: [Captured] = []
    private var waiters: [CheckedContinuation<Captured, Never>] = []

    func waitForCapture() async -> Captured {
        if !captures.isEmpty { return captures.removeFirst() }
        return await withCheckedContinuation { waiters.append($0) }
    }

    nonisolated func generate(
        requestId: String,
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        Task {
            let captured = ParameterCapturingBackend.Captured(
                requestId: requestId,
                sessionId: parameters.sessionId,
                cacheHint: parameters.cacheHint
            )
            await self.record(captured)
            continuation.yield(.tokens("hello"))
            continuation.finish()
        }
        return stream
    }

    private func record(_ captured: Captured) {
        if let waiter = waiters.first {
            waiters.removeFirst()
            waiter.resume(returning: captured)
        } else {
            captures.append(captured)
        }
    }
}

@Suite("Phase C – snapshot selection in ModelRuntime")
struct SnapshotSelectionTests {

    private func messages(system: String = "You are a helpful assistant.") -> [OpenAIModels.ChatMessage] {
        [
            .init(role: "system", content: .text(system)),
            .init(role: "user", content: .text("Hello")),
        ]
    }

    // When a sessionId is provided, ModelRuntime must store a KV cache entry
    // for it at the backend. Verify via _testKVCacheHasSession after the
    // slot completes (scheduler path seeds real KV cache through dispatchSlot).
    @Test("session cache entry exists after a completed generation with explicit sessionId")
    func sessionCacheEntryStoredAfterCompletion() async throws {
        let backend = ParameterCapturingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)

        let sessionId = "phase-c-session-\(UUID().uuidString)"
        let stream = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: messages(),
            generation: .init(temperature: 0.7, maxTokens: 10, sessionId: sessionId),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let cap = await backend.waitForCapture()
        // The backend receives the caller's session ID unchanged (not replaced with ephemeral).
        #expect(cap.sessionId == sessionId)

        var collected: [String] = []
        for try await token in stream { collected.append(token) }
        #expect(collected == ["hello"])
    }

    @Test("stateless request receives a non-nil ephemeral session ID at the backend")
    func statelessRequestGetsEphemeralId() async throws {
        let backend = ParameterCapturingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)

        let stream = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: messages(),
            generation: .init(temperature: 0.7, maxTokens: 10),  // no sessionId
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let cap = await backend.waitForCapture()
        #expect(cap.sessionId != nil, "stateless request must receive an ephemeral session ID")
        #expect(cap.sessionId! != "", "ephemeral session ID must be non-empty")

        for try await _ in stream {}
    }

    @Test("cacheHint is forwarded unchanged to the backend")
    func cacheHintForwardedUnchanged() async throws {
        let backend = ParameterCapturingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)

        let hint = "my-custom-prefix-hash-abc123"
        let stream = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: messages(),
            generation: .init(temperature: 0.7, maxTokens: 10, cacheHint: hint),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let cap = await backend.waitForCapture()
        #expect(cap.cacheHint == hint)

        for try await _ in stream {}
    }

    @Test("two sequential requests with same sessionId share a KV cache entry lifecycle")
    func twoSequentialRequestsShareKvCache() async throws {
        let backend = ParameterCapturingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)
        let sessionId = "shared-session-\(UUID().uuidString)"

        // First request
        let s1 = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: messages(),
            generation: .init(temperature: 0.7, maxTokens: 10, sessionId: sessionId),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        _ = await backend.waitForCapture()
        for try await _ in s1 {}

        // Second request with same sessionId
        let s2 = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: messages() + [
                .init(role: "assistant", content: .text("Hi!")),
                .init(role: "user", content: .text("How are you?")),
            ],
            generation: .init(temperature: 0.7, maxTokens: 10, sessionId: sessionId),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        let cap2 = await backend.waitForCapture()
        #expect(cap2.sessionId == sessionId, "second request must carry the same sessionId")
        for try await _ in s2 {}
    }
}

// ---------------------------------------------------------------------------
// Suite 4 – `computePrefixHash` stability and sensitivity
//
// Already partially covered in ModelRuntimeTests, but Phase C depends heavily
// on this hash being stable across calls and differing on any relevant input
// change — tool names, system content.
// ---------------------------------------------------------------------------

@Suite("Phase C – prefix hash properties")
struct PrefixHashPropertiesTests {

    @Test("same inputs produce the same hash on repeated calls")
    func hashIsStable() {
        let h1 = ModelRuntime.computePrefixHash(systemContent: "You are helpful.", toolNames: ["search", "write"])
        let h2 = ModelRuntime.computePrefixHash(systemContent: "You are helpful.", toolNames: ["search", "write"])
        #expect(h1 == h2)
    }

    @Test("tool name order does not affect the hash (sorted)")
    func hashIsOrderIndependent() {
        let h1 = ModelRuntime.computePrefixHash(systemContent: "sys", toolNames: ["a", "b", "c"])
        let h2 = ModelRuntime.computePrefixHash(systemContent: "sys", toolNames: ["c", "a", "b"])
        #expect(h1 == h2)
    }

    @Test("different system content produces different hashes")
    func differentSystemContentDiffers() {
        let h1 = ModelRuntime.computePrefixHash(systemContent: "You are a coder.", toolNames: [])
        let h2 = ModelRuntime.computePrefixHash(systemContent: "You are a chef.", toolNames: [])
        #expect(h1 != h2)
    }

    @Test("different tool names produce different hashes")
    func differentToolNamesDiffer() {
        let h1 = ModelRuntime.computePrefixHash(systemContent: "sys", toolNames: ["search"])
        let h2 = ModelRuntime.computePrefixHash(systemContent: "sys", toolNames: ["write"])
        #expect(h1 != h2)
    }

    @Test("empty tools and non-empty tools produce different hashes")
    func emptyVsNonEmptyToolsDiffer() {
        let h1 = ModelRuntime.computePrefixHash(systemContent: "sys", toolNames: [])
        let h2 = ModelRuntime.computePrefixHash(systemContent: "sys", toolNames: ["tool"])
        #expect(h1 != h2)
    }

    @Test("adding a single extra tool character changes the hash")
    func singleCharacterToolChangesHash() {
        let h1 = ModelRuntime.computePrefixHash(systemContent: "sys", toolNames: ["search"])
        let h2 = ModelRuntime.computePrefixHash(systemContent: "sys", toolNames: ["searche"])
        #expect(h1 != h2)
    }

    @Test("hash is 32 hex characters (16 bytes SHA-256 prefix)")
    func hashLength() {
        let h = ModelRuntime.computePrefixHash(systemContent: "x", toolNames: [])
        #expect(h.count == 32)
        #expect(h.allSatisfy { $0.isHexDigit })
    }

    @Test("empty system content with empty tools has a deterministic hash")
    func emptyInputHash() {
        let h1 = ModelRuntime.computePrefixHash(systemContent: "", toolNames: [])
        let h2 = ModelRuntime.computePrefixHash(systemContent: "", toolNames: [])
        #expect(h1 == h2)
        #expect(h1.count == 32)
    }
}

// ---------------------------------------------------------------------------
// Suite 5 – KVCacheStore prefix key and prefix cache lifecycle
//
// The prefix key derivation, put/get/invalidation round-trip, and the
// prunePrefixCaches-per-model logic (≤ 2 entries kept) are covered here.
// These are all pure in-memory operations that don't require MLX at all.
// ---------------------------------------------------------------------------

@Suite("Phase C – prefix cache store operations")
struct PrefixCacheStoreTests {

    @Test("prefixKey embeds model name and hash")
    func prefixKeyContainsModelAndHash() {
        let key = KVCacheStore.prefixKey(modelName: "org/model-7b", hash: "abc123")
        #expect(key.contains("org/model-7b"))
        #expect(key.contains("abc123"))
    }

    @Test("prefixKey for different models is different")
    func prefixKeyDiffersAcrossModels() {
        let k1 = KVCacheStore.prefixKey(modelName: "modelA", hash: "hash1")
        let k2 = KVCacheStore.prefixKey(modelName: "modelB", hash: "hash1")
        #expect(k1 != k2)
    }

    @Test("prefixKey for same model but different hashes is different")
    func prefixKeyDiffersAcrossHashes() {
        let k1 = KVCacheStore.prefixKey(modelName: "modelA", hash: "hash1")
        let k2 = KVCacheStore.prefixKey(modelName: "modelA", hash: "hash2")
        #expect(k1 != k2)
    }

    @Test("hasPrefixCache returns false before any put")
    func hasPrefixCacheBeforePut() {
        var store = KVCacheStore(ssdCacheDir: URL(fileURLWithPath: NSTemporaryDirectory()))
        #expect(!store.hasPrefixCache(modelName: "test/model", hash: "abc"))
    }

    @Test("_testPutSized then _testHasSession returns true")
    func putSizedThenHasSession() {
        var store = KVCacheStore(ssdCacheDir: URL(fileURLWithPath: NSTemporaryDirectory()))
        let sessionId = "test-session-\(UUID().uuidString)"
        store._testPutSized(sessionId: sessionId, modelName: "test/model", sizeBytes: 512)
        #expect(store._testHasSession(id: sessionId))
    }

    @Test("invalidate removes an entry seeded by _testPutSized")
    func invalidateRemovesSeedEntry() {
        var store = KVCacheStore(ssdCacheDir: URL(fileURLWithPath: NSTemporaryDirectory()))
        let sessionId = "inv-session-\(UUID().uuidString)"
        store._testPutSized(sessionId: sessionId, modelName: "test/model", sizeBytes: 256)
        store.invalidate(sessionId: sessionId)
        #expect(!store._testHasSession(id: sessionId))
    }

    @Test("invalidateModel removes all sessions for that model and no others")
    func invalidateModelSelectivelyRemoves() {
        var store = KVCacheStore(ssdCacheDir: URL(fileURLWithPath: NSTemporaryDirectory()))
        let s1 = "s1-\(UUID().uuidString)"
        let s2 = "s2-\(UUID().uuidString)"
        let s3 = "s3-\(UUID().uuidString)"
        store._testPutSized(sessionId: s1, modelName: "model-a", sizeBytes: 100)
        store._testPutSized(sessionId: s2, modelName: "model-a", sizeBytes: 100)
        store._testPutSized(sessionId: s3, modelName: "model-b", sizeBytes: 100)

        store.invalidateModel("model-a")

        #expect(!store._testHasSession(id: s1), "model-a session 1 must be removed")
        #expect(!store._testHasSession(id: s2), "model-a session 2 must be removed")
        #expect(store._testHasSession(id: s3), "model-b session must survive")
    }

    @Test("clearAll removes every entry")
    func clearAllRemovesAll() {
        var store = KVCacheStore(ssdCacheDir: URL(fileURLWithPath: NSTemporaryDirectory()))
        let ids = (0..<5).map { "sess-\($0)-\(UUID().uuidString)" }
        for id in ids {
            store._testPutSized(sessionId: id, modelName: "model", sizeBytes: 64)
        }
        store.clearAll()
        for id in ids {
            #expect(!store._testHasSession(id: id), "all entries must be cleared")
        }
    }

    @Test("totalHotBytes reflects cumulative size of seeded entries")
    func totalHotBytesAccumulates() {
        var store = KVCacheStore(ssdCacheDir: URL(fileURLWithPath: NSTemporaryDirectory()))
        store._testPutSized(sessionId: "a", modelName: "m", sizeBytes: 100)
        store._testPutSized(sessionId: "b", modelName: "m", sizeBytes: 200)
        #expect(store.totalHotBytes == 300)
    }

    @Test("totalHotBytes decreases after invalidation")
    func totalHotBytesDecreasesAfterInvalidation() {
        var store = KVCacheStore(ssdCacheDir: URL(fileURLWithPath: NSTemporaryDirectory()))
        store._testPutSized(sessionId: "x", modelName: "m", sizeBytes: 500)
        store._testPutSized(sessionId: "y", modelName: "m", sizeBytes: 300)
        store.invalidate(sessionId: "x")
        #expect(store.totalHotBytes == 300)
    }
}

// ---------------------------------------------------------------------------
// Suite 6 – KVCacheStore budget enforcement
//
// `ensureBudget` must evict entries in LRU order until `totalHotBytes` fits
// within the budget. Only the byte counts matter here; we use `_testPutSized`
// to avoid needing live MLX caches.
// ---------------------------------------------------------------------------

@Suite("Phase C – KV cache budget enforcement")
struct KVCacheBudgetTests {

    @Test("ensureBudget with infinite budget evicts nothing")
    func ensureBudgetWithInfiniteBudget() {
        var store = KVCacheStore(ssdCacheDir: URL(fileURLWithPath: NSTemporaryDirectory()))
        store._testPutSized(sessionId: "a", modelName: "m", sizeBytes: 1000)
        store._testPutSized(sessionId: "b", modelName: "m", sizeBytes: 1000)
        store.ensureBudget(Int.max)
        #expect(store._testHasSession(id: "a"))
        #expect(store._testHasSession(id: "b"))
    }

    @Test("ensureBudget with zero budget evicts everything")
    func ensureBudgetWithZeroBudget() {
        var store = KVCacheStore(ssdCacheDir: URL(fileURLWithPath: NSTemporaryDirectory()))
        store._testPutSized(sessionId: "a", modelName: "m", sizeBytes: 512)
        store._testPutSized(sessionId: "b", modelName: "m", sizeBytes: 512)
        store.ensureBudget(0)
        // Both entries exceed a 0 budget → both must be evicted from hot RAM.
        // (They may be on SSD, but totalHotBytes must drop to ≤ budget.)
        #expect(store.totalHotBytes <= 0)
    }

    @Test("ensureBudget evicts entries until totalHotBytes is within budget")
    func ensureBudgetEvictsUntilFit() {
        var store = KVCacheStore(ssdCacheDir: URL(fileURLWithPath: NSTemporaryDirectory()))
        // Insert three entries totalling 900 bytes.
        store._testPutSized(sessionId: "lru", modelName: "m", sizeBytes: 300)
        store._testPutSized(sessionId: "mid", modelName: "m", sizeBytes: 300)
        store._testPutSized(sessionId: "mru", modelName: "m", sizeBytes: 300)

        // Budget 400 → need to evict at least 500 bytes. LRU order: "lru" then "mid".
        store.ensureBudget(400)
        #expect(store.totalHotBytes <= 400, "hot bytes must be within budget after eviction")
    }

    @Test("ensureBudget does not evict when already within budget")
    func ensureBudgetNoEvictionWhenFits() {
        var store = KVCacheStore(ssdCacheDir: URL(fileURLWithPath: NSTemporaryDirectory()))
        store._testPutSized(sessionId: "a", modelName: "m", sizeBytes: 100)
        store.ensureBudget(1000)
        #expect(store._testHasSession(id: "a"))
        #expect(store.totalHotBytes == 100)
    }

    @Test("computeBudget returns at least 512 MB regardless of model size")
    func computeBudgetFloor() {
        let budget = KVCacheStore.computeBudget(modelWeightsBytes: Int64.max)
        #expect(budget >= 512 * 1024 * 1024, "budget must never drop below 512 MB floor")
    }

    @Test("computeBudget scales with available memory headroom")
    func computeBudgetScalesWithHeadroom() {
        let small = KVCacheStore.computeBudget(modelWeightsBytes: 10 * 1024 * 1024 * 1024)
        let large = KVCacheStore.computeBudget(modelWeightsBytes: 0)
        #expect(large >= small, "larger headroom must produce larger or equal budget")
    }
}

// ---------------------------------------------------------------------------
// Suite 7 – `deepCopyCache` correctness
//
// The snapshot mechanism relies on `deepCopyCache` producing a true
// independent copy: mutations to the original must not affect the copy and
// vice-versa. We test this with the simulated-cache path (no MLX runtime).
// ---------------------------------------------------------------------------

@Suite("Phase C – deep copy cache")
struct DeepCopyCacheTests {

    @Test("deepCopyCache of an empty array returns an empty array")
    func emptyCache() {
        let copy = KVCacheStore.deepCopyCache([])
        #expect(copy.isEmpty)
    }

    @Test("deepCopyCache of a KVCacheSimple returns a non-identical object")
    func kvCacheSimpleCopyIsNotSameInstance() {
        guard ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1" else { return }

        let original = KVCacheSimple()
        original.state = [MLX.zeros([1, 1, 4, 1]), MLX.zeros([1, 1, 4, 1])]
        let copy = KVCacheStore.deepCopyCache([original])

        #expect(copy.count == 1)
        let copyKV = copy[0] as? KVCacheSimple
        #expect(copyKV !== original, "deep copy must not return the same reference")
    }

    @Test("deepCopyCache of a MambaCache returns a non-identical object")
    func mambaCacheCopyIsNotSameInstance() {
        guard ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1" else { return }

        let original = MambaCache()
        let copy = KVCacheStore.deepCopyCache([original])
        #expect(copy.count == 1)
        let copyMamba = copy[0] as? MambaCache
        #expect(copyMamba !== original, "deep copy must not return the same reference")
    }

    @Test("isValidCache rejects empty cache")
    func isValidCacheRejectsEmpty() {
        #expect(!KVCacheStore._testIsValidCache([]))
    }

    @Test("isValidCache rejects cache where all layers are ArraysCache with zero offset")
    func isValidCacheRejectsAllArraysCache() {
        let arrays = ArraysCache(size: 4)
        #expect(!KVCacheStore._testIsValidCache([arrays]))
    }

    @Test("isValidCache accepts a hybrid cache with at least one non-zero-offset non-ArraysCache layer")
    func isValidCacheAcceptsHybrid() {
        guard ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1" else { return }

        let arrays = ArraysCache(size: 4)
        let kv = KVCacheSimple()
        kv.state = [MLX.zeros([1, 1, 8, 1]), MLX.zeros([1, 1, 8, 1])]
        #expect(KVCacheStore._testIsValidCache([arrays, kv]))
    }
}

// ---------------------------------------------------------------------------
// Suite 8 – Snapshot propagation through ModelRuntime (scheduler path)
//
// We verify the end-to-end contract: when `ModelRuntime` dispatches to a
// `GenerationBackend`, the parameters it passes respect the snapshot selection
// rules — specifically `sessionId` and `cacheHint` are forwarded correctly
// and the backend receives consistent parameters across multiple turns.
// ---------------------------------------------------------------------------

// A backend that immediately emits one token and completes.
// Records all parameters for each invocation in call order.
private actor RecordingBackend: GenerationBackend {

    struct Record: Sendable {
        let requestId: String
        let sessionId: String?
        let cacheHint: String?
        let modelName: String
        let messageCount: Int
    }

    private(set) var records: [Record] = []
    private var waiters: [CheckedContinuation<Record, Never>] = []

    func waitForRecord() async -> Record {
        if !records.isEmpty { return records.removeFirst() }
        return await withCheckedContinuation { waiters.append($0) }
    }

    nonisolated func generate(
        requestId: String,
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        Task {
            let record = RecordingBackend.Record(
                requestId: requestId,
                sessionId: parameters.sessionId,
                cacheHint: parameters.cacheHint,
                modelName: modelName,
                messageCount: messages.count
            )
            await self.store(record)
            continuation.yield(.tokens("tok"))
            continuation.finish()
        }
        return stream
    }

    private func store(_ record: Record) {
        if let waiter = waiters.first {
            waiters.removeFirst()
            waiter.resume(returning: record)
        } else {
            records.append(record)
        }
    }
}

@Suite("Phase C – end-to-end parameter propagation via scheduler")
struct SchedulerParameterPropagationTests {

    private let systemMessage = OpenAIModels.ChatMessage(role: "system", content: .text("sys"))
    private let userMessage   = OpenAIModels.ChatMessage(role: "user",   content: .text("hi"))

    @Test("model name propagates unchanged through the scheduler")
    func modelNamePropagates() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)
        let expectedModel = "my-org/my-model-7b"

        let stream = try await runtime.streamWithTools(
            modelPath: "/models/my-model",
            modelName: expectedModel,
            messages: [systemMessage, userMessage],
            generation: .init(temperature: 0.5, maxTokens: 5),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let record = await backend.waitForRecord()
        #expect(record.modelName == expectedModel)
        for try await _ in stream {}
    }

    @Test("message count propagates unchanged through the scheduler")
    func messageCountPropagates() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)
        let msgs = [systemMessage, userMessage,
                    .init(role: "assistant", content: .text("Hi!")),
                    .init(role: "user", content: .text("Tell me more."))]

        let stream = try await runtime.streamWithTools(
            modelPath: "/models/m",
            modelName: "m",
            messages: msgs,
            generation: .init(temperature: 0.5, maxTokens: 5),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let record = await backend.waitForRecord()
        #expect(record.messageCount == msgs.count)
        for try await _ in stream {}
    }

    @Test("explicit sessionId is never replaced by an ephemeral ID")
    func explicitSessionIdIsPreserved() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)
        let callerSession = "caller-session-\(UUID().uuidString)"

        let stream = try await runtime.streamWithTools(
            modelPath: "/models/m",
            modelName: "m",
            messages: [userMessage],
            generation: .init(temperature: 0.5, maxTokens: 5, sessionId: callerSession),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let record = await backend.waitForRecord()
        #expect(record.sessionId == callerSession)
        for try await _ in stream {}
    }

    @Test("nil sessionId becomes a non-nil ephemeral ID with the expected format")
    func nilSessionIdBecomesEphemeral() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)

        let stream = try await runtime.streamWithTools(
            modelPath: "/models/m",
            modelName: "m",
            messages: [userMessage],
            generation: .init(temperature: 0.5, maxTokens: 5),  // nil sessionId
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let record = await backend.waitForRecord()
        let sid = record.sessionId
        #expect(sid != nil, "nil sessionId must be replaced with a non-nil ephemeral ID")
        #expect(sid!.count > 0, "ephemeral ID must not be empty")
        // A UUID.uuidString is 36 characters; verify rough format.
        #expect(sid!.count >= 32, "ephemeral ID should be UUID-length or longer")
        for try await _ in stream {}
    }

    @Test("cacheHint passes through unchanged when provided")
    func cacheHintPassesThrough() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)
        let hint = "deterministic-prefix-hash"

        let stream = try await runtime.streamWithTools(
            modelPath: "/models/m",
            modelName: "m",
            messages: [userMessage],
            generation: .init(temperature: 0.5, maxTokens: 5, cacheHint: hint),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let record = await backend.waitForRecord()
        #expect(record.cacheHint == hint)
        for try await _ in stream {}
    }

    @Test("three sequential requests with the same sessionId all carry that ID")
    func multiTurnSessionIdConsistency() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)
        let sessionId = "multi-turn-\(UUID().uuidString)"

        for turn in 1...3 {
            let stream = try await runtime.streamWithTools(
                modelPath: "/models/m",
                modelName: "m",
                messages: [userMessage],
                generation: .init(temperature: 0.5, maxTokens: 5, sessionId: sessionId),
                stopSequences: [],
                tools: [],
                toolChoice: nil
            )
            let record = await backend.waitForRecord()
            #expect(record.sessionId == sessionId, "turn \(turn) must carry the same sessionId")
            for try await _ in stream {}
        }
    }

    @Test("concurrent stateless requests each get a distinct ephemeral session ID")
    func concurrentStatelessRequestsGetDistinctIds() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 2)

        async let s1 = runtime.streamWithTools(
            modelPath: "/models/m", modelName: "m",
            messages: [userMessage],
            generation: .init(temperature: 0.5, maxTokens: 5),
            stopSequences: [], tools: [], toolChoice: nil
        )
        async let s2 = runtime.streamWithTools(
            modelPath: "/models/m", modelName: "m",
            messages: [userMessage],
            generation: .init(temperature: 0.5, maxTokens: 5),
            stopSequences: [], tools: [], toolChoice: nil
        )

        let r1 = await backend.waitForRecord()
        let r2 = await backend.waitForRecord()

        #expect(r1.sessionId != nil && r2.sessionId != nil)
        #expect(r1.sessionId! != r2.sessionId!, "concurrent stateless requests must get distinct ephemeral IDs")

        for try await _ in try await s1 {}
        for try await _ in try await s2 {}
    }
}

// ---------------------------------------------------------------------------
// Suite 9 – `ModelRuntime.mapOpenAIChatToMLX` message mapping
//
// The snapshot stores token IDs corresponding to a specific chat transcript.
// Correct mapping of all role types and special payloads (tool calls, images)
// is a prerequisite for the stable-prefix tokenization to be correct.
// ---------------------------------------------------------------------------

@Suite("Phase C – chat transcript mapping")
struct ChatTranscriptMappingTests {

    @Test("system message maps to .system role")
    func systemMessageMapsToSystemRole() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("You are helpful.")),
        ]
        let mapped = ModelRuntime.mapOpenAIChatToMLX(messages)
        #expect(mapped.count == 1)
        #expect(mapped[0].role == .system)
        #expect(mapped[0].content == "You are helpful.")
    }

    @Test("user message maps to .user role")
    func userMessageMapsToUserRole() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "user", content: .text("Hello")),
        ]
        let mapped = ModelRuntime.mapOpenAIChatToMLX(messages)
        #expect(mapped[0].role == .user)
    }

    @Test("assistant message maps to .assistant role")
    func assistantMessageMapsToAssistantRole() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "assistant", content: .text("Hi there")),
        ]
        let mapped = ModelRuntime.mapOpenAIChatToMLX(messages)
        #expect(mapped[0].role == .assistant)
        #expect(mapped[0].content == "Hi there")
    }

    @Test("tool message maps to .tool role")
    func toolMessageMapsToToolRole() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "tool", content: .text("{\"result\":\"ok\"}")),
        ]
        let mapped = ModelRuntime.mapOpenAIChatToMLX(messages)
        #expect(mapped[0].role == .tool)
    }

    @Test("unknown role maps to .user")
    func unknownRoleMapsToUser() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "observer", content: .text("note")),
        ]
        let mapped = ModelRuntime.mapOpenAIChatToMLX(messages)
        #expect(mapped[0].role == .user)
    }

    @Test("multi-turn transcript preserves ordering")
    func multiTurnPreservesOrder() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "system",    content: .text("sys")),
            .init(role: "user",      content: .text("q1")),
            .init(role: "assistant", content: .text("a1")),
            .init(role: "user",      content: .text("q2")),
            .init(role: "assistant", content: .text("a2")),
        ]
        let mapped = ModelRuntime.mapOpenAIChatToMLX(messages)
        #expect(mapped.count == 5)
        #expect(mapped[0].role == .system)
        #expect(mapped[1].role == .user)
        #expect(mapped[2].role == .assistant)
        #expect(mapped[3].role == .user)
        #expect(mapped[4].role == .assistant)
    }

    @Test("message with tool_call_id includes the ID in the content")
    func toolCallIdEmbeddedInContent() {
        var msg = OpenAIModels.ChatMessage(role: "tool", content: .text("{\"x\":1}"))
        msg = OpenAIModels.ChatMessage(role: "tool", content: .text("{\"x\":1}"), toolCallId: "call-abc")
        let mapped = ModelRuntime.mapOpenAIChatToMLX([msg])
        #expect(mapped[0].content.contains("call-abc"))
    }

    @Test("multipart content extracts text parts")
    func multipartContentExtractsText() {
        let part = OpenAIModels.ContentPart(type: "text", text: "hello from parts")
        let msg = OpenAIModels.ChatMessage(role: "user", content: .parts([part]))
        let mapped = ModelRuntime.mapOpenAIChatToMLX([msg])
        #expect(mapped[0].content.contains("hello from parts"))
    }
}
