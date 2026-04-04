import Foundation

public struct RemoteProviderConfig: Codable, Sendable, Equatable {
    public let name: String
    public let baseURL: String
    public let apiKey: String?
    public let apiKeyEnvironmentVariable: String?
    public let env: [String: String]
    public let enabled: Bool

    public init(
        name: String,
        baseURL: String,
        apiKey: String? = nil,
        apiKeyEnvironmentVariable: String? = nil,
        env: [String: String] = [:],
        enabled: Bool = true
    ) {
        self.name = name
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.apiKeyEnvironmentVariable = apiKeyEnvironmentVariable
        self.env = env
        self.enabled = enabled
    }

    public static func custom(
        name: String,
        baseURL: String,
        apiKey: String? = nil,
        apiKeyEnvironmentVariable: String? = nil,
        env: [String: String] = [:]
    ) -> RemoteProviderConfig {
        RemoteProviderConfig(
            name: name,
            baseURL: baseURL,
            apiKey: apiKey,
            apiKeyEnvironmentVariable: apiKeyEnvironmentVariable,
            env: env
        )
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        baseURL = try c.decode(String.self, forKey: .baseURL)
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey)
        apiKeyEnvironmentVariable = try c.decodeIfPresent(String.self, forKey: .apiKeyEnvironmentVariable)
        env = try (c.decodeIfPresent([String: String].self, forKey: .env)) ?? [:]
        enabled = try (c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    }

    public func resolvedAPIKey(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        if let apiKey, !apiKey.isEmpty {
            return apiKey
        }
        for key in env.keys.sorted() {
            let inline = env[key] ?? ""
            if !inline.isEmpty { return inline }
            if let value = environment[key], !value.isEmpty { return value }
        }
        if
            let apiKeyEnvironmentVariable,
            let value = environment[apiKeyEnvironmentVariable],
            !value.isEmpty
        {
            return value
        }
        return nil
    }
}
