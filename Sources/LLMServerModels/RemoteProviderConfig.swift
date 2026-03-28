import Foundation

public struct RemoteProviderConfig: Codable, Sendable, Equatable {
    public let name: String
    public let baseURL: String
    public let apiKey: String?
    public let apiKeyEnvironmentVariable: String?
    public let enabled: Bool

    public init(
        name: String,
        baseURL: String,
        apiKey: String? = nil,
        apiKeyEnvironmentVariable: String? = nil,
        enabled: Bool = true
    ) {
        self.name = name
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.apiKeyEnvironmentVariable = apiKeyEnvironmentVariable
        self.enabled = enabled
    }

    public static func openai(apiKey: String? = nil, apiKeyEnvironmentVariable: String? = "OPENAI_API_KEY") -> RemoteProviderConfig {
        RemoteProviderConfig(name: "openai", baseURL: "https://api.openai.com/v1", apiKey: apiKey, apiKeyEnvironmentVariable: apiKeyEnvironmentVariable)
    }

    public static func gemini(apiKey: String? = nil, apiKeyEnvironmentVariable: String? = "GEMINI_API_KEY") -> RemoteProviderConfig {
        RemoteProviderConfig(name: "gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta", apiKey: apiKey, apiKeyEnvironmentVariable: apiKeyEnvironmentVariable)
    }

    public static func custom(
        name: String,
        baseURL: String,
        apiKey: String? = nil,
        apiKeyEnvironmentVariable: String? = nil
    ) -> RemoteProviderConfig {
        RemoteProviderConfig(
            name: name,
            baseURL: baseURL,
            apiKey: apiKey,
            apiKeyEnvironmentVariable: apiKeyEnvironmentVariable
        )
    }

    public func resolvedAPIKey(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        if let apiKey, !apiKey.isEmpty {
            return apiKey
        }
        if let apiKeyEnvironmentVariable,
           let value = environment[apiKeyEnvironmentVariable],
           !value.isEmpty {
            return value
        }
        return nil
    }
}
