import Foundation

public struct BenchmarkSummary: Codable, Sendable, Equatable {
    public let modelID: String
    public let backendIdentifier: String
    public let recordedAt: Date
    public let timeToFirstTokenMilliseconds: Double?
    public let promptTokensPerSecond: Double?
    public let decodeTokensPerSecond: Double?
    public let peakMemoryBytes: Int64?
    public let cacheStats: PrefixCacheStats

    private enum CodingKeys: String, CodingKey {
        case modelID, backendIdentifier, recordedAt, timeToFirstTokenMilliseconds
        case promptTokensPerSecond, decodeTokensPerSecond, peakMemoryBytes, cacheStats
    }

    private init(
        modelID: String,
        backendIdentifier: String,
        recordedAt: Date,
        timeToFirstTokenMilliseconds: Double?,
        promptTokensPerSecond: Double?,
        decodeTokensPerSecond: Double?,
        peakMemoryBytes: Int64?,
        cacheStats: PrefixCacheStats
    ) {
        self.modelID = modelID
        self.backendIdentifier = backendIdentifier
        self.recordedAt = recordedAt
        self.timeToFirstTokenMilliseconds = timeToFirstTokenMilliseconds
        self.promptTokensPerSecond = promptTokensPerSecond
        self.decodeTokensPerSecond = decodeTokensPerSecond
        self.peakMemoryBytes = peakMemoryBytes
        self.cacheStats = cacheStats
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            modelID: container.decode(String.self, forKey: .modelID),
            backendIdentifier: container.decode(String.self, forKey: .backendIdentifier),
            recordedAt: container.decode(Date.self, forKey: .recordedAt),
            timeToFirstTokenMilliseconds: container.decodeIfPresent(Double.self, forKey: .timeToFirstTokenMilliseconds),
            promptTokensPerSecond: container.decodeIfPresent(Double.self, forKey: .promptTokensPerSecond),
            decodeTokensPerSecond: container.decodeIfPresent(Double.self, forKey: .decodeTokensPerSecond),
            peakMemoryBytes: container.decodeIfPresent(Int64.self, forKey: .peakMemoryBytes),
            cacheStats: container.decode(PrefixCacheStats.self, forKey: .cacheStats)
        )
    }
}
