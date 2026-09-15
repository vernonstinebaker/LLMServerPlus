import Foundation

public enum DistributedInferenceMode: String, Codable, Sendable, CaseIterable {
    case off
    case auto
    case replica
    case pipelined
    case wired
}

public enum DistributedTrustMode: String, Codable, Sendable, CaseIterable {
    case tofu
    case allowlist
    case denyAll
}

public struct DistributedStaticPeer: Codable, Sendable, Equatable {
    public var host: String
    public var port: Int

    public init(host: String, port: Int) {
        self.host = host
        self.port = port
    }
}

public struct DistributedInferenceConfig: Codable, Sendable, Equatable {
    public var mode: DistributedInferenceMode
    public var discoveryEnabled: Bool
    public var trustMode: DistributedTrustMode
    public var allowedPeerFingerprints: [String]
    public var staticPeers: [DistributedStaticPeer]

    public init(
        mode: DistributedInferenceMode = .off,
        discoveryEnabled: Bool = false,
        trustMode: DistributedTrustMode = .tofu,
        allowedPeerFingerprints: [String] = [],
        staticPeers: [DistributedStaticPeer] = []
    ) {
        self.mode = mode
        self.discoveryEnabled = discoveryEnabled
        self.trustMode = trustMode
        self.allowedPeerFingerprints = allowedPeerFingerprints
        self.staticPeers = staticPeers
    }
}

public struct DistributedInferenceDiagnostics: Codable, Sendable, Equatable {
    public var configuredMode: DistributedInferenceMode
    public var effectiveMode: String
    public var discoveryEnabled: Bool
    public var staticPeerCount: Int
    public var trustMode: DistributedTrustMode
    public var jacclAvailable: Bool
    public var anyDistributedBackendAvailable: Bool
    public var executionReady: Bool
    public var recommendedAction: String
    public var notes: [String]

    public init(
        configuredMode: DistributedInferenceMode,
        effectiveMode: String,
        discoveryEnabled: Bool,
        staticPeerCount: Int,
        trustMode: DistributedTrustMode,
        jacclAvailable: Bool,
        anyDistributedBackendAvailable: Bool,
        executionReady: Bool,
        recommendedAction: String,
        notes: [String]
    ) {
        self.configuredMode = configuredMode
        self.effectiveMode = effectiveMode
        self.discoveryEnabled = discoveryEnabled
        self.staticPeerCount = staticPeerCount
        self.trustMode = trustMode
        self.jacclAvailable = jacclAvailable
        self.anyDistributedBackendAvailable = anyDistributedBackendAvailable
        self.executionReady = executionReady
        self.recommendedAction = recommendedAction
        self.notes = notes
    }

    public static func evaluationOnly(
        configuredMode: DistributedInferenceMode,
        discoveryEnabled: Bool,
        staticPeerCount: Int,
        trustMode: DistributedTrustMode,
        jacclAvailable: Bool,
        anyDistributedBackendAvailable: Bool,
        recommendedAction: String,
        notes: [String]
    ) -> DistributedInferenceDiagnostics {
        DistributedInferenceDiagnostics(
            configuredMode: configuredMode,
            effectiveMode: configuredMode == .off ? "local-only" : "evaluation-only",
            discoveryEnabled: discoveryEnabled,
            staticPeerCount: staticPeerCount,
            trustMode: trustMode,
            jacclAvailable: jacclAvailable,
            anyDistributedBackendAvailable: anyDistributedBackendAvailable,
            executionReady: false,
            recommendedAction: recommendedAction,
            notes: notes
        )
    }
}
