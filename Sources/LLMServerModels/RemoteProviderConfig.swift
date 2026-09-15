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
        func normalized(_ value: String?) -> String? {
            guard let value else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        if let apiKey = normalized(apiKey) {
            return apiKey
        }
        for key in env.keys.sorted() {
            if let inline = normalized(env[key]) {
                return inline
            }
            if let value = normalized(environment[key]) {
                return value
            }
        }
        if
            let apiKeyEnvironmentVariable,
            let value = normalized(environment[apiKeyEnvironmentVariable])
        {
            return value
        }
        return nil
    }
}

public extension RemoteProviderConfig {
    /// Validates that `baseURL` is a well-formed HTTP(S) URL with a non-empty
    /// host. Returns a human-readable error or `nil` when valid.
    static func validateBaseURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "base URL is empty" }
        guard let url = URL(string: trimmed), url.host != nil else {
            return "base URL is not a valid URL: \(trimmed)"
        }
        guard url.scheme == "http" || url.scheme == "https" else {
            return "base URL scheme must be http or https: \(trimmed)"
        }
        return nil
    }
}
