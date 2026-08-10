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

    public init(
        backendIdentifier: String,
        streamMode: MLXStreamMode,
        appliedWiredLimitMB: Int?,
        speculativeProfile: SpeculativeDecodingProfile = .off,
        speculativeActive: Bool = false,
        activeDraftStrategy: String? = nil,
        activeDrafterPath: String? = nil,
        speculativeFallbackReason: String? = nil
    ) {
        self.backendIdentifier = backendIdentifier
        self.streamMode = streamMode
        self.appliedWiredLimitMB = appliedWiredLimitMB
        self.speculativeProfile = speculativeProfile
        self.speculativeActive = speculativeActive
        self.activeDraftStrategy = activeDraftStrategy
        self.activeDrafterPath = activeDrafterPath
        self.speculativeFallbackReason = speculativeFallbackReason
    }
}
