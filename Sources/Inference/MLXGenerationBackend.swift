import Foundation
import LLMServerModels
@preconcurrency import MLXLMCommon

public actor MLXGenerationBackend: GenerationBackend {
    /// Product decision: an undeclared call is delivered to the client as a
    /// structured tool call; the library default stays reject-undeclared.
    static let generationToolCallPolicy = ToolCallPolicy(authorization: .surfaceToClient)

    public nonisolated let identifier: GenerationBackendIdentifier = .mlx
    public nonisolated let streamMode: MLXStreamMode
    let maxPromptTokens: Int?
    let residencyBudget: ModelResidencyBudget?
    let enablePromptLookup: Bool

    enum BackendError: LocalizedError {
        case promptExceedsKVCacheLimit(tokenCount: Int, limit: Int)

        var errorDescription: String? {
            switch self {
            case let .promptExceedsKVCacheLimit(tokenCount, limit):
                "prompt has \(tokenCount) tokens but the configured local KV cache limit is \(limit); "
                    + "compact the conversation or raise the local cache limit"
            }
        }
    }

    struct ModelEntry {
        let container: ModelContainer
        let weightsSizeBytes: Int64
    }

    struct ResidentModelSlot {
        let entry: ModelEntry
        var batchEngine: BatchEngine?
        var mtpDrafter: MTPDrafterContainer?
        var lastUsedAt: Date
        var idleEvictionTask: Task<Void, Never>?
        var activeGenerations = 0
    }

    enum ModelSlotState {
        case loading(Task<ModelEntry, Error>)
        case ready(ResidentModelSlot)

        var readySlot: ResidentModelSlot? {
            if case let .ready(slot) = self { return slot }
            return nil
        }

        var isReady: Bool {
            readySlot != nil
        }
    }

    struct UncheckedMTPDrafter: @unchecked Sendable {
        let model: any MTPDrafterModel
    }

    var modelSlots: [String: ModelSlotState] = [:]
    var cachedConfig: RuntimeConfig?
    var cacheInvalidationCount = 0
    var prefixCacheTracker = PrefixCacheTracker()
    #if DEBUG || ENABLE_TESTING
        var lastAppliedDraftStrategy: DraftStrategy?
    #endif
    let idleTimeoutSeconds: Int
    let maxCachedModels: Int
    let maxConcurrentInferenceSlots: Int
    let compiledDecodeMultiSlotEnabled: Bool
    let kvCachePolicy: KVCachePolicy
    let prefixCachePolicy: PrefixCachePolicy
    let preambleCache: PreambleCache
    let sessionCache: SessionCache
    let carriedSessionLane: CarriedSessionLane
    let directGenerationGate = DirectGenerationGate()
    let sessionKeyPolicy: SessionKeyResolver.Policy
    let runtimeOverrides: RuntimeConfig.Overrides

    public init(
        idleTimeoutSeconds: Int = 0,
        maxCachedModels: Int = 1,
        maxConcurrentInferenceSlots: Int = 1,
        compiledDecodeMultiSlotEnabled: Bool = false,
        kvCachePolicy: KVCachePolicy = .auto,
        prefixCachePolicy: PrefixCachePolicy = .init(),
        runtimeOverrides: RuntimeConfig.Overrides = .init(),
        streamMode: MLXStreamMode = .scopedNewStream,
        maxPromptTokens: Int? = nil,
        residencyBudget: ModelResidencyBudget? = nil,
        maxCarriedSessions: Int = 1,
        implicitSessionReuseFromUser: Bool = true,
        implicitSessionReuseFromPrefix: Bool = false,
        enablePromptLookup: Bool = false
    ) {
        self.idleTimeoutSeconds = idleTimeoutSeconds
        self.maxCachedModels = maxCachedModels
        self.maxConcurrentInferenceSlots = max(1, maxConcurrentInferenceSlots)
        self.compiledDecodeMultiSlotEnabled = compiledDecodeMultiSlotEnabled
        self.kvCachePolicy = kvCachePolicy
        self.prefixCachePolicy = prefixCachePolicy
        let preambleCache = PreambleCache(maxEntries: prefixCachePolicy.maxPrefixCachesPerModel)
        self.preambleCache = preambleCache
        sessionCache = SessionCache(
            maxEntries: prefixCachePolicy.maxPrefixCachesPerModel,
            preambleCache: preambleCache
        )
        carriedSessionLane = CarriedSessionLane(maxActive: maxCarriedSessions)
        sessionKeyPolicy = SessionKeyResolver.Policy(
            implicitFromUser: implicitSessionReuseFromUser,
            implicitFromPrefix: implicitSessionReuseFromPrefix
        )
        let effectiveStreamMode = runtimeOverrides.streamMode ?? streamMode
        self.runtimeOverrides = RuntimeConfig.Overrides(
            topP: runtimeOverrides.topP,
            kvBits: runtimeOverrides.kvBits,
            kvGroup: runtimeOverrides.kvGroup,
            quantStart: runtimeOverrides.quantStart,
            maxKV: runtimeOverrides.maxKV,
            prefillStep: runtimeOverrides.prefillStep,
            streamMode: effectiveStreamMode
        )
        self.streamMode = effectiveStreamMode
        self.maxPromptTokens = maxPromptTokens
        self.residencyBudget = residencyBudget
        self.enablePromptLookup = enablePromptLookup
    }

    static func validatePromptTokenCount(_ tokenCount: Int, maxKVSize: Int?, maxPromptTokens: Int? = nil) throws {
        if let maxPromptTokens, tokenCount > maxPromptTokens {
            throw SchedulerError.promptTooLong(tokenCount: tokenCount, limit: maxPromptTokens)
        }
        guard let maxKVSize, tokenCount > maxKVSize else { return }
        throw BackendError.promptExceedsKVCacheLimit(tokenCount: tokenCount, limit: maxKVSize)
    }

    public func prefixCacheStats() async -> PrefixCacheStats {
        var stats = prefixCacheTracker.makeStats(invalidations: cacheInvalidationCount)
        stats.hits = stats.sessionCacheHits + stats.prefixCacheHits
        stats.misses = stats.sessionCacheMisses + stats.prefixCacheMisses
        return stats
    }

    public func concurrencySnapshot() async -> BackendConcurrencySnapshot? {
        var pendingCount = 0
        var activeCount = 0
        for state in modelSlots.values {
            guard case let .ready(slot) = state, let engine = slot.batchEngine else { continue }
            pendingCount += await engine.pendingCount
            activeCount += await engine.activeCount
        }
        return BackendConcurrencySnapshot(pendingCount: pendingCount, activeCount: activeCount)
    }

    public func residentModelsSnapshot() async -> [ResidentModelSnapshot] {
        modelSlots.keys.sorted().compactMap { name in
            guard let state = modelSlots[name] else { return nil }
            switch state {
            case .loading:
                return ResidentModelSnapshot(model: name, state: .loading, weightsBytes: 0, activeGenerations: 0)
            case let .ready(slot):
                return ResidentModelSnapshot(
                    model: name,
                    state: .ready,
                    weightsBytes: slot.entry.weightsSizeBytes,
                    activeGenerations: slot.activeGenerations
                )
            }
        }
    }

    func getConfig() async -> RuntimeConfig {
        if let cachedConfig { return cachedConfig }
        let config = await RuntimeConfig.snapshot(
            modelWeightsBytes: totalWeightsBytes(),
            policy: kvCachePolicy,
            overrides: runtimeOverrides
        )
        cachedConfig = config
        return config
    }

    func totalWeightsBytes() -> Int64 {
        modelSlots.values.reduce(Int64(0)) { partial, state in
            partial + (state.readySlot?.entry.weightsSizeBytes ?? 0)
        }
    }
}

#if DEBUG || ENABLE_TESTING
    extension MLXGenerationBackend {
        func _testCachedModelNames() -> Set<String> {
            Set(modelSlots.compactMap { $0.value.isReady ? $0.key : nil })
        }

        func _testActiveModelCount() -> Int {
            modelSlots.values.count(where: \.isReady)
        }

        func _testHasIdleEvictionTask(for name: String) -> Bool {
            modelSlots[name]?.readySlot?.idleEvictionTask != nil
        }

        func _testIdleTimeoutSeconds() -> Int {
            idleTimeoutSeconds
        }

        func _testMaxConcurrentInferenceSlots() -> Int {
            maxConcurrentInferenceSlots
        }

        func _testShouldEnableCompiledBatchDecode() -> Bool {
            maxConcurrentInferenceSlots == 1 || compiledDecodeMultiSlotEnabled
        }

        func _testPrefixCachePolicy() -> PrefixCachePolicy {
            prefixCachePolicy
        }

        func _testCacheInvalidationCount() -> Int {
            cacheInvalidationCount
        }

        func _testLastAppliedDraftStrategy() -> DraftStrategy? {
            lastAppliedDraftStrategy
        }

        func _testLastSessionReuse() async -> Bool {
            await sessionCache.debugLastReuse()
        }

        func _testLastSessionOutcome() async -> String {
            await sessionCache.debugLastOutcome()
        }

        func _testSimulateCompletedGeneration(modelName: String, sessionId: String?, cacheHint: String?) {
            prefixCacheTracker.recordLookup(modelName: modelName, sessionId: sessionId, cacheHint: cacheHint)
            prefixCacheTracker.commit(
                modelName: modelName,
                sessionId: sessionId,
                cacheHint: cacheHint,
                maxPrefixCachesPerModel: prefixCachePolicy.maxPrefixCachesPerModel
            )
        }

        func _testRecordCacheLookup(modelName: String, sessionId: String?, cacheHint: String?) {
            prefixCacheTracker.recordLookup(modelName: modelName, sessionId: sessionId, cacheHint: cacheHint)
        }

        func _testRecordCarriedOutcome(reused: Bool) {
            prefixCacheTracker.recordCarriedOutcome(reused: reused)
        }

        func _testPreambleCacheCount() async -> Int {
            await preambleCache.debugEntryCount()
        }

        func _testInsertPreambleAnchor(modelName: String, digest: String) async {
            let key = PreambleCacheKey(modelName: modelName, digest: digest)
            await preambleCache._testInsertAnchor(key: key, onClear: {})
        }
    }
#endif
