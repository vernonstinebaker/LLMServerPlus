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

    public static func openai(apiKeyRef: String = "openai") -> RemoteProviderConfig {
        RemoteProviderConfig(name: "openai", baseURL: "https://api.openai.com/v1", apiKeyRef: apiKeyRef)
    }

    public static func gemini(apiKeyRef: String = "gemini") -> RemoteProviderConfig {
        RemoteProviderConfig(name: "gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta", apiKeyRef: apiKeyRef)
    }

    public static func custom(name: String, baseURL: String, apiKeyRef: String? = nil) -> RemoteProviderConfig {
        RemoteProviderConfig(name: name, baseURL: baseURL, apiKeyRef: apiKeyRef ?? name)
    }
}
