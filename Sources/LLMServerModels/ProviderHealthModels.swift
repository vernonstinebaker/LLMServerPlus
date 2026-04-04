import Foundation

public struct ProviderHealthEntry: Codable, Sendable {
    public let name: String
    public let reachable: Bool
    public let latencyMs: Double?
    public let lastError: String?

    public init(name: String, reachable: Bool, latencyMs: Double?, lastError: String? = nil) {
        self.name = name
        self.reachable = reachable
        self.latencyMs = latencyMs
        self.lastError = lastError
    }
}

public struct ProvidersHealthResponse: Codable, Sendable {
    public let providers: [ProviderHealthEntry]

    public init(providers: [ProviderHealthEntry]) {
        self.providers = providers
    }
}
