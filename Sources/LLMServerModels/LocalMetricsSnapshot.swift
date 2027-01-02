import Foundation

public enum ResidentModelState: String, Codable, Sendable, Equatable {
    case loading
    case ready
}

public struct ResidentModelSnapshot: Codable, Sendable, Equatable {
    public let model: String
    public let state: ResidentModelState
    public let weightsBytes: Int64
    public let activeGenerations: Int

    public init(model: String, state: ResidentModelState, weightsBytes: Int64, activeGenerations: Int) {
        self.model = model
        self.state = state
        self.weightsBytes = weightsBytes
        self.activeGenerations = activeGenerations
    }
}

public struct ModelTokenCounters: Codable, Sendable, Equatable {
    public let model: String
    public let promptTokens: Int
    public let cachedPromptTokens: Int
    public let generationTokens: Int
    public let completedRequests: Int
    public let failedRequests: Int
    public let cancelledRequests: Int
    public let specDraftTokens: Int
    public let specAcceptedTokens: Int

    public init(
        model: String,
        promptTokens: Int,
        cachedPromptTokens: Int,
        generationTokens: Int,
        completedRequests: Int,
        failedRequests: Int,
        cancelledRequests: Int,
        specDraftTokens: Int,
        specAcceptedTokens: Int
    ) {
        self.model = model
        self.promptTokens = promptTokens
        self.cachedPromptTokens = cachedPromptTokens
        self.generationTokens = generationTokens
        self.completedRequests = completedRequests
        self.failedRequests = failedRequests
        self.cancelledRequests = cancelledRequests
        self.specDraftTokens = specDraftTokens
        self.specAcceptedTokens = specAcceptedTokens
    }
}

public struct HistogramBucket: Codable, Sendable, Equatable {
    public let upperBound: Double
    public let count: Int

    public init(upperBound: Double, count: Int) {
        self.upperBound = upperBound
        self.count = count
    }
}

public struct HistogramSnapshot: Codable, Sendable, Equatable {
    public let buckets: [HistogramBucket]
    public let sum: Double
    public let count: Int

    public init(buckets: [HistogramBucket], sum: Double, count: Int) {
        self.buckets = buckets
        self.sum = sum
        self.count = count
    }

    public static let empty = HistogramSnapshot(buckets: [], sum: 0, count: 0)
}

public struct LiveThroughputSnapshot: Codable, Sendable, Equatable {
    public let activePrefilling: Int
    public let activeDecoding: Int
    public let liveDecodeTokensPerSecond: Double
    public let lastDecodeTokensPerSecond: Double?
    public let lastPrefillTokensPerSecond: Double?
    public let lastModel: String?

    public init(
        activePrefilling: Int,
        activeDecoding: Int,
        liveDecodeTokensPerSecond: Double,
        lastDecodeTokensPerSecond: Double? = nil,
        lastPrefillTokensPerSecond: Double? = nil,
        lastModel: String? = nil
    ) {
        self.activePrefilling = activePrefilling
        self.activeDecoding = activeDecoding
        self.liveDecodeTokensPerSecond = liveDecodeTokensPerSecond
        self.lastDecodeTokensPerSecond = lastDecodeTokensPerSecond
        self.lastPrefillTokensPerSecond = lastPrefillTokensPerSecond
        self.lastModel = lastModel
    }

    public static let empty = LiveThroughputSnapshot(
        activePrefilling: 0,
        activeDecoding: 0,
        liveDecodeTokensPerSecond: 0
    )
}

public struct MLXMemorySnapshot: Codable, Sendable, Equatable {
    public let activeBytes: Int64
    public let cacheBytes: Int64
    public let peakBytes: Int64
    public let cacheLimitBytes: Int64
    public let residentWeightsBytes: Int64
    public let appliedWiredLimitBytes: Int64?

    public init(
        activeBytes: Int64,
        cacheBytes: Int64,
        peakBytes: Int64,
        cacheLimitBytes: Int64,
        residentWeightsBytes: Int64,
        appliedWiredLimitBytes: Int64?
    ) {
        self.activeBytes = activeBytes
        self.cacheBytes = cacheBytes
        self.peakBytes = peakBytes
        self.cacheLimitBytes = cacheLimitBytes
        self.residentWeightsBytes = residentWeightsBytes
        self.appliedWiredLimitBytes = appliedWiredLimitBytes
    }
}

public struct LocalMetricsSnapshot: Codable, Sendable, Equatable {
    public let processStartTimeSeconds: Double
    public let queueStatus: QueueStatusSnapshot
    public let prefixCache: PrefixCacheStats
    public let residentModels: [ResidentModelSnapshot]
    public let modelCounters: [ModelTokenCounters]
    public let throughput: LiveThroughputSnapshot
    public let ttftSeconds: HistogramSnapshot
    public let tpotSeconds: HistogramSnapshot
    public let memory: MLXMemorySnapshot?

    public init(
        processStartTimeSeconds: Double,
        queueStatus: QueueStatusSnapshot,
        prefixCache: PrefixCacheStats,
        residentModels: [ResidentModelSnapshot] = [],
        modelCounters: [ModelTokenCounters] = [],
        throughput: LiveThroughputSnapshot = .empty,
        ttftSeconds: HistogramSnapshot = .empty,
        tpotSeconds: HistogramSnapshot = .empty,
        memory: MLXMemorySnapshot? = nil
    ) {
        self.processStartTimeSeconds = processStartTimeSeconds
        self.queueStatus = queueStatus
        self.prefixCache = prefixCache
        self.residentModels = residentModels
        self.modelCounters = modelCounters
        self.throughput = throughput
        self.ttftSeconds = ttftSeconds
        self.tpotSeconds = tpotSeconds
        self.memory = memory
    }

    public func with(processStartTimeSeconds: Double) -> LocalMetricsSnapshot {
        LocalMetricsSnapshot(
            processStartTimeSeconds: processStartTimeSeconds,
            queueStatus: queueStatus,
            prefixCache: prefixCache,
            residentModels: residentModels,
            modelCounters: modelCounters,
            throughput: throughput,
            ttftSeconds: ttftSeconds,
            tpotSeconds: tpotSeconds,
            memory: memory
        )
    }
}
