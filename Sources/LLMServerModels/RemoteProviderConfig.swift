import Foundation

public struct RemoteProviderConfig: Codable, Sendable, Equatable {
    public let name: String
    public let baseURL: String
    public let apiKey: String?
    public let apiKeyEnvironmentVariable: String?
    public let env: [String: String]
    public let headers: [String: String]
    public let enabled: Bool
    /// Per-model overrides for the JSON key that carries a `role: tool`
    /// result upstream. Unlisted models read `content` (standard OpenAI);
    /// Responses-backed gateway models (e.g. OpenCode Go's subq-savant)
    /// expect the `function_call_output` field `output`.
    public let toolResultFields: [String: ToolResultField]
    /// Redaction presence flag: `true` when a stored (redacted) `apiKey`
    /// exists. Always `false` on decode unless explicitly provided.
    public let hasInlineAPIKey: Bool
    /// Redaction presence flag: `true` when any env value was redacted.
    public let hasStoredEnvValue: Bool

    public init(
        name: String,
        baseURL: String,
        apiKey: String? = nil,
        apiKeyEnvironmentVariable: String? = nil,
        env: [String: String] = [:],
        headers: [String: String] = [:],
        enabled: Bool = true,
        toolResultFields: [String: ToolResultField] = [:],
        hasInlineAPIKey: Bool = false,
        hasStoredEnvValue: Bool = false
    ) {
        self.name = name
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.apiKeyEnvironmentVariable = apiKeyEnvironmentVariable
        self.env = env
        self.headers = headers
        self.enabled = enabled
        self.toolResultFields = toolResultFields
        self.hasInlineAPIKey = hasInlineAPIKey
        self.hasStoredEnvValue = hasStoredEnvValue
    }

    public static func custom(
        name: String,
        baseURL: String,
        apiKey: String? = nil,
        apiKeyEnvironmentVariable: String? = nil,
        env: [String: String] = [:],
        headers: [String: String] = [:]
    ) -> RemoteProviderConfig {
        RemoteProviderConfig(
            name: name,
            baseURL: baseURL,
            apiKey: apiKey,
            apiKeyEnvironmentVariable: apiKeyEnvironmentVariable,
            env: env,
            headers: headers
        )
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        baseURL = try c.decode(String.self, forKey: .baseURL)
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey)
        apiKeyEnvironmentVariable = try c.decodeIfPresent(String.self, forKey: .apiKeyEnvironmentVariable)
        env = try (c.decodeIfPresent([String: String].self, forKey: .env)) ?? [:]
        headers = try (c.decodeIfPresent([String: String].self, forKey: .headers)) ?? [:]
        enabled = try (c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        toolResultFields =
            try (c.decodeIfPresent([String: ToolResultField].self, forKey: .toolResultFields)) ?? [:]
        hasInlineAPIKey = try (c.decodeIfPresent(Bool.self, forKey: .hasInlineAPIKey)) ?? false
        hasStoredEnvValue = try (c.decodeIfPresent(Bool.self, forKey: .hasStoredEnvValue)) ?? false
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

public extension RemoteProviderConfig {
    /// GET /providers redaction: response entries never carry inline API keys
    /// or stored environment values — `apiKey` is nil and stored env values are
    /// replaced with empty strings. Presence is observable via
    /// `hasInlineAPIKey` / `hasStoredEnvValue`.
    func redacted() -> RemoteProviderConfig {
        RemoteProviderConfig(
            name: name,
            baseURL: baseURL,
            apiKey: nil,
            apiKeyEnvironmentVariable: apiKeyEnvironmentVariable,
            env: env.mapValues { $0.isEmpty ? $0 : "" },
            headers: headers.mapValues { $0.isEmpty ? $0 : "" },
            enabled: enabled,
            toolResultFields: toolResultFields,
            hasInlineAPIKey: apiKey?.isEmpty == false,
            hasStoredEnvValue: env.values.contains { !$0.isEmpty }
        )
    }

    /// Upsert merge: empty secrets in `incoming` mean "keep the stored value".
    /// A nil/empty `apiKey`, empty env values, and empty header values inherit
    /// from `existing`. An empty `headers` map keeps the stored headers so
    /// management clients that do not surface headers cannot clear them by
    /// omission; a non-empty map replaces the set, merging per-key empties.
    func mergingSecrets(from existing: RemoteProviderConfig?) -> RemoteProviderConfig {
        let effectiveAPIKey = apiKey?.isEmpty != false ? (existing?.apiKey) : apiKey
        var effectiveEnv = env
        if let existing {
            for (key, value) in effectiveEnv where value.isEmpty {
                if let stored = existing.env[key], !stored.isEmpty {
                    effectiveEnv[key] = stored
                }
            }
        }
        effectiveEnv = effectiveEnv.filter { !$0.value.isEmpty }
        var effectiveHeaders = headers.isEmpty ? (existing?.headers ?? [:]) : headers
        for (key, value) in effectiveHeaders where value.isEmpty {
            if let stored = existing?.headers[key], !stored.isEmpty {
                effectiveHeaders[key] = stored
            }
        }
        return RemoteProviderConfig(
            name: name,
            baseURL: baseURL,
            apiKey: effectiveAPIKey,
            apiKeyEnvironmentVariable: apiKeyEnvironmentVariable,
            env: effectiveEnv,
            headers: effectiveHeaders,
            enabled: enabled,
            toolResultFields: toolResultFields
        )
    }
}
