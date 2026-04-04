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

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(reachable, forKey: .reachable)
        try container.encodeIfPresent(latencyMs, forKey: .latencyMs)
        try container.encode(lastError, forKey: .lastError)
    }
}

public struct ProvidersHealthResponse: Codable, Sendable {
    public let providers: [ProviderHealthEntry]

    public init(providers: [ProviderHealthEntry]) {
        self.providers = providers
    }
}
