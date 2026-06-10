import Foundation

public enum RuntimeProfile: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case fast
    case balanced
    case longContext = "long_context"
    case agent

    public var overrides: RuntimeProfileOverrides {
        switch self {
        case .fast:
            RuntimeProfileOverrides(kvBits: nil, maxKV: 4096, prefillStep: 512)
        case .balanced:
            RuntimeProfileOverrides()
        case .longContext:
            RuntimeProfileOverrides(kvBits: 8, maxKV: 32768, prefillStep: 4096)
        case .agent:
            RuntimeProfileOverrides(kvBits: 8, maxKV: 8192, prefillStep: 1024)
        }
    }

    public var displayName: String {
        switch self {
        case .fast:
            "Fast"
        case .balanced:
            "Balanced"
        case .longContext:
            "Long Context"
        case .agent:
            "Agent"
        }
    }
}

public struct RuntimeProfileOverrides: Sendable, Equatable {
    public let kvBits: Int?
    public let maxKV: Int?
    public let prefillStep: Int?

    public init(kvBits: Int? = nil, maxKV: Int? = nil, prefillStep: Int? = nil) {
        self.kvBits = kvBits
        self.maxKV = maxKV
        self.prefillStep = prefillStep
    }
}
