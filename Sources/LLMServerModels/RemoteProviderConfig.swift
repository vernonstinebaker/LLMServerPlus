import Foundation

public struct RemoteProviderConfig: Codable, Sendable, Equatable {
    public let name: String
    public let baseURL: String
    public let apiKeyRef: String
    public let enabled: Bool

    public init(name: String, baseURL: String, apiKeyRef: String, enabled: Bool = true) {
        self.name = name
        self.baseURL = baseURL
        self.apiKeyRef = apiKeyRef
        self.enabled = enabled
    }

    public static func openai(apiKey: String) -> RemoteProviderConfig {
        RemoteProviderConfig(name: "openai", baseURL: "https://api.openai.com/v1", apiKeyRef: apiKey)
    }

    public static func gemini(apiKey: String) -> RemoteProviderConfig {
        RemoteProviderConfig(name: "gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta", apiKeyRef: apiKey)
    }

    public static func custom(name: String, baseURL: String, apiKey: String) -> RemoteProviderConfig {
        RemoteProviderConfig(name: name, baseURL: baseURL, apiKeyRef: apiKey)
    }
}
