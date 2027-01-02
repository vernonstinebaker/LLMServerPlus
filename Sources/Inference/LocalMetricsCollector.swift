import Foundation
import LLMServerModels

public enum RequestOutcomeStatus: Sendable, Equatable {
    case ok
    case error
    case cancelled
}

public struct CompletionMetricsRecord: Sendable {
    public let id: UUID
    public let model: String
    public let promptTokens: Int
    public let cachedPromptTokens: Int
    public let completionTokens: Int
    public let status: RequestOutcomeStatus
    public let stats: GenerationRuntimeStats?

    public init(
        id: UUID,
        model: String,
        promptTokens: Int,
        cachedPromptTokens: Int,
        completionTokens: Int,
        status: RequestOutcomeStatus,
        stats: GenerationRuntimeStats? = nil
    ) {
        self.id = id
        self.model = model
        self.promptTokens = max(0, promptTokens)
        self.cachedPromptTokens = max(0, cachedPromptTokens)
        self.completionTokens = max(0, completionTokens)
        self.status = status
        self.stats = stats
    }
}

public struct MetricsSnapshotInputs: Sendable {
    public let queueStatus: QueueStatusSnapshot
    public let prefixCache: PrefixCacheStats
    public let residentModels: [ResidentModelSnapshot]
    public let memory: MLXMemorySnapshot?
    public let now: Date

    public init(
        queueStatus: QueueStatusSnapshot,
        prefixCache: PrefixCacheStats,
        residentModels: [ResidentModelSnapshot] = [],
        memory: MLXMemorySnapshot? = nil,
        now: Date = Date()
    ) {
        self.queueStatus = queueStatus
        self.prefixCache = prefixCache
        self.residentModels = residentModels
        self.memory = memory
        self.now = now
    }
}

struct PrometheusHistogram: Sendable {
    private let bounds: [Double]
    private var bucketCounts: [Int]
    private var sum: Double = 0
    private var count: Int = 0

    static let defaultTTFTBuckets: [Double] = [0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0, 10.0, 30.0]
    static let defaultTPOTBuckets: [Double] = [0.005, 0.01, 0.02, 0.03, 0.05, 0.1, 0.25, 0.5]

    init(bounds: [Double]) {
        self.bounds = bounds
        bucketCounts = Array(repeating: 0, count: bounds.count)
    }

    mutating func observe(_ value: Double) {
        guard value.isFinite, value >= 0 else { return }
        sum += value
        count += 1
        for (index, bound) in bounds.enumerated() where value <= bound {
            bucketCounts[index] += 1
        }
    }

    func snapshot() -> HistogramSnapshot {
        let buckets = zip(bounds, bucketCounts).map { HistogramBucket(upperBound: $0, count: $1) }
        return HistogramSnapshot(buckets: buckets, sum: sum, count: count)
    }
}

actor LocalMetricsCollector {
    private struct MutableCounters {
        var promptTokens = 0
        var cachedPromptTokens = 0
        var generationTokens = 0
        var completedRequests = 0
        var failedRequests = 0
        var cancelledRequests = 0
        var specDraftTokens = 0
        var specAcceptedTokens = 0

        func snapshot(model: String) -> ModelTokenCounters {
            ModelTokenCounters(
                model: model,
                promptTokens: promptTokens,
                cachedPromptTokens: cachedPromptTokens,
                generationTokens: generationTokens,
                completedRequests: completedRequests,
                failedRequests: failedRequests,
                cancelledRequests: cancelledRequests,
                specDraftTokens: specDraftTokens,
                specAcceptedTokens: specAcceptedTokens
            )
        }
    }

    private struct ActiveRequestState {
        let model: String
        let startedAt: Date
        var firstTokenAt: Date?
        var emittedChunks: Int = 0
        var isDecoding: Bool = false
    }

    let processStartTimeSeconds: Double
    private var modelCounters: [String: MutableCounters] = [:]
    private var activeRequests: [UUID: ActiveRequestState] = [:]
    private var lastDecodeTPS: Double?
    private var lastPrefillTPS: Double?
    private var lastModel: String?
    private var ttftHistogram = PrometheusHistogram(bounds: PrometheusHistogram.defaultTTFTBuckets)
    private var tpotHistogram = PrometheusHistogram(bounds: PrometheusHistogram.defaultTPOTBuckets)

    init(processStartTimeSeconds: Double = Date().timeIntervalSince1970) {
        self.processStartTimeSeconds = processStartTimeSeconds
    }

    func beginRequest(id: UUID, model: String, startedAt: Date = Date()) {
        activeRequests[id] = ActiveRequestState(model: model, startedAt: startedAt)
    }

    func recordStreamChunk(id: UUID, at: Date = Date()) {
        guard var state = activeRequests[id] else { return }
        if !state.isDecoding {
            state.isDecoding = true
            state.firstTokenAt = at
            ttftHistogram.observe(at.timeIntervalSince(state.startedAt))
        }
        state.emittedChunks += 1
        activeRequests[id] = state
    }

    func completeRequest(_ record: CompletionMetricsRecord) {
        activeRequests.removeValue(forKey: record.id)
        var counters = modelCounters[record.model] ?? MutableCounters()
        counters.promptTokens += record.promptTokens
        counters.cachedPromptTokens += record.cachedPromptTokens
        counters.generationTokens += record.completionTokens
        switch record.status {
        case .ok:
            counters.completedRequests += 1
        case .error:
            counters.failedRequests += 1
        case .cancelled:
            counters.cancelledRequests += 1
        }
        if let stats = record.stats {
            if let drafted = stats.proposedDraftTokens, drafted > 0 {
                counters.specDraftTokens += drafted
            }
            if let accepted = stats.acceptedDraftTokens, accepted > 0 {
                counters.specAcceptedTokens += accepted
            }
            recordLastStats(stats, model: record.model, completionTokens: record.completionTokens)
        }
        modelCounters[record.model] = counters
    }

    func abortRequest(id: UUID, model: String, cancelled: Bool) {
        guard let removed = activeRequests.removeValue(forKey: id) else { return }
        let targetModel = removed.model.isEmpty ? model : removed.model
        var counters = modelCounters[targetModel] ?? MutableCounters()
        if cancelled {
            counters.cancelledRequests += 1
        } else {
            counters.failedRequests += 1
        }
        modelCounters[targetModel] = counters
    }

    func snapshot(_ inputs: MetricsSnapshotInputs) -> LocalMetricsSnapshot {
        let throughput = computeThroughput(now: inputs.now)
        let sortedCounters = modelCounters.keys.sorted().compactMap { key in
            modelCounters[key]?.snapshot(model: key)
        }
        return LocalMetricsSnapshot(
            processStartTimeSeconds: processStartTimeSeconds,
            queueStatus: inputs.queueStatus,
            prefixCache: inputs.prefixCache,
            residentModels: inputs.residentModels,
            modelCounters: sortedCounters,
            throughput: throughput,
            ttftSeconds: ttftHistogram.snapshot(),
            tpotSeconds: tpotHistogram.snapshot(),
            memory: inputs.memory
        )
    }

    private func recordLastStats(_ stats: GenerationRuntimeStats, model: String, completionTokens: Int) {
        var updatedModel = false
        if let decodeTPS = stats.decodeTokensPerSecond, decodeTPS.isFinite, decodeTPS > 0 {
            lastDecodeTPS = decodeTPS
            updatedModel = true
        }
        if let prefillTPS = stats.promptTokensPerSecond, prefillTPS.isFinite, prefillTPS > 0 {
            lastPrefillTPS = prefillTPS
            updatedModel = true
        }
        if updatedModel {
            lastModel = model
        }
        if completionTokens > 1, let generateTime = stats.generateTimeSeconds, generateTime > 0 {
            tpotHistogram.observe(generateTime / Double(completionTokens - 1))
        }
    }

    private func computeThroughput(now: Date) -> LiveThroughputSnapshot {
        var prefilling = 0
        var decoding = 0
        var liveTPS = 0.0
        for state in activeRequests.values {
            if state.isDecoding {
                decoding += 1
                if let firstTokenAt = state.firstTokenAt {
                    let elapsed = max(0.05, now.timeIntervalSince(firstTokenAt))
                    liveTPS += Double(state.emittedChunks) / elapsed
                }
            } else {
                prefilling += 1
            }
        }
        return LiveThroughputSnapshot(
            activePrefilling: prefilling,
            activeDecoding: decoding,
            liveDecodeTokensPerSecond: decoding > 0 ? liveTPS : 0,
            lastDecodeTokensPerSecond: lastDecodeTPS,
            lastPrefillTokensPerSecond: lastPrefillTPS,
            lastModel: lastModel
        )
    }
}
