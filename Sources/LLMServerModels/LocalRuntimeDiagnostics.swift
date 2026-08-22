import Foundation

public struct LocalRuntimeDiagnostics: Codable, Sendable, Equatable {
    public let backendIdentifier: String
    public let streamMode: MLXStreamMode
    public let appliedWiredLimitMB: Int?
    public let speculativeProfile: SpeculativeDecodingProfile
    public let speculativeActive: Bool
    public let activeDraftStrategy: String?
    public let activeDrafterPath: String?
    public let speculativeFallbackReason: String?
    public let activeModelID: String?
    public let runtimeProfile: RuntimeProfile
    public let queueStatus: QueueStatusSnapshot
    public let cacheStats: PrefixCacheStats
    public let mlxMemoryCacheLimitBytes: Int?
    public let rollingLatency: RollingLatencyDiagnostics?
    public let lastGenerationStats: GenerationRuntimeStats?
    public let speculativeBlockSize: Int

    public init(
        backendIdentifier: String,
        streamMode: MLXStreamMode,
        appliedWiredLimitMB: Int?,
        speculativeProfile: SpeculativeDecodingProfile = .off,
        speculativeActive: Bool = false,
        activeDraftStrategy: String? = nil,
        activeDrafterPath: String? = nil,
        speculativeFallbackReason: String? = nil,
        activeModelID: String? = nil,
        runtimeProfile: RuntimeProfile = .balanced,
        queueStatus: QueueStatusSnapshot = .init(queueDepth: 0, activeSlots: 0, queueCapacity: 0, slotCapacity: 0),
        cacheStats: PrefixCacheStats = .init(),
        mlxMemoryCacheLimitBytes: Int? = nil,
        rollingLatency: RollingLatencyDiagnostics? = nil,
        lastGenerationStats: GenerationRuntimeStats? = nil,
        speculativeBlockSize: Int = SpeculativeDecodingLimits.defaultBlockSize
    ) {
        self.backendIdentifier = backendIdentifier
        self.streamMode = streamMode
        self.appliedWiredLimitMB = appliedWiredLimitMB
        self.speculativeProfile = speculativeProfile
        self.speculativeActive = speculativeActive
        self.activeDraftStrategy = activeDraftStrategy
        self.activeDrafterPath = activeDrafterPath
        self.speculativeFallbackReason = speculativeFallbackReason
        self.activeModelID = activeModelID
        self.runtimeProfile = runtimeProfile
        self.queueStatus = queueStatus
        self.cacheStats = cacheStats
        self.mlxMemoryCacheLimitBytes = mlxMemoryCacheLimitBytes
        self.rollingLatency = rollingLatency
        self.lastGenerationStats = lastGenerationStats
        self.speculativeBlockSize = SpeculativeDecodingLimits.clampBlockSize(speculativeBlockSize)
    }

    private enum CodingKeys: String, CodingKey {
        case backendIdentifier, streamMode, appliedWiredLimitMB, speculativeProfile, speculativeActive
        case activeDraftStrategy, activeDrafterPath, speculativeFallbackReason, activeModelID
        case runtimeProfile, queueStatus, cacheStats, mlxMemoryCacheLimitBytes, rollingLatency
        case lastGenerationStats, speculativeBlockSize
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            backendIdentifier: container.decodeIfPresent(String.self, forKey: .backendIdentifier) ?? "mlx",
            streamMode: container.decodeIfPresent(MLXStreamMode.self, forKey: .streamMode) ?? .scopedNewStream,
            appliedWiredLimitMB: container.decodeIfPresent(Int.self, forKey: .appliedWiredLimitMB),
            speculativeProfile: container.decodeIfPresent(SpeculativeDecodingProfile.self, forKey: .speculativeProfile)
                ?? .off,
            speculativeActive: container.decodeIfPresent(Bool.self, forKey: .speculativeActive) ?? false,
            activeDraftStrategy: container.decodeIfPresent(String.self, forKey: .activeDraftStrategy),
            activeDrafterPath: container.decodeIfPresent(String.self, forKey: .activeDrafterPath),
            speculativeFallbackReason: container.decodeIfPresent(String.self, forKey: .speculativeFallbackReason),
            activeModelID: container.decodeIfPresent(String.self, forKey: .activeModelID),
            runtimeProfile: container.decodeIfPresent(RuntimeProfile.self, forKey: .runtimeProfile) ?? .balanced,
            queueStatus: container.decodeIfPresent(QueueStatusSnapshot.self, forKey: .queueStatus)
                ?? .init(queueDepth: 0, activeSlots: 0, queueCapacity: 0, slotCapacity: 0),
            cacheStats: container.decodeIfPresent(PrefixCacheStats.self, forKey: .cacheStats) ?? .init(),
            mlxMemoryCacheLimitBytes: container.decodeIfPresent(Int.self, forKey: .mlxMemoryCacheLimitBytes),
            rollingLatency: container.decodeIfPresent(RollingLatencyDiagnostics.self, forKey: .rollingLatency),
            lastGenerationStats: container.decodeIfPresent(GenerationRuntimeStats.self, forKey: .lastGenerationStats),
            speculativeBlockSize: container.decodeIfPresent(Int.self, forKey: .speculativeBlockSize)
                ?? SpeculativeDecodingLimits.defaultBlockSize
        )
    }
}
