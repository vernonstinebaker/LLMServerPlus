import Foundation
import LLMServerModels

public struct SpeculativeDecodingResolution: Sendable, Equatable {
    public let profile: SpeculativeDecodingProfile
    public let strategy: DraftStrategy?
    public let drafterPath: String?
    public let fallbackReason: String?

    public init(
        profile: SpeculativeDecodingProfile,
        strategy: DraftStrategy? = nil,
        drafterPath: String? = nil,
        fallbackReason: String? = nil
    ) {
        self.profile = profile
        self.strategy = strategy
        self.drafterPath = drafterPath
        self.fallbackReason = fallbackReason
    }

    public var isActive: Bool {
        strategy != nil && drafterPath != nil
    }
}
