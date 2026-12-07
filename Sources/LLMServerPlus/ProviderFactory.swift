import LLMServerModels
import Providers

enum OpenAIProviderFactory {
    static let providerTypeName = "openai"
    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService {
        OpenAIProvider(
            baseURL: config.baseURL, apiKey: apiKey, headers: config.headers,
            toolResultFields: config.toolResultFields
        )
    }
}

enum GeminiProviderFactory {
    static let providerTypeName = "gemini"
    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService {
        GeminiProvider(baseURL: config.baseURL, apiKey: apiKey, headers: config.headers)
    }
}

enum AnthropicProviderFactory {
    static let providerTypeName = "anthropic"
    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService {
        AnthropicProvider(baseURL: config.baseURL, apiKey: apiKey, headers: config.headers)
    }
}

enum ProviderRegistry {
    private typealias MakeProvider = (RemoteProviderConfig, String) -> any ProviderService

    private nonisolated(unsafe) static let registry: [String: MakeProvider] = [
        OpenAIProviderFactory.providerTypeName: OpenAIProviderFactory.make,
        GeminiProviderFactory.providerTypeName: GeminiProviderFactory.make,
        AnthropicProviderFactory.providerTypeName: AnthropicProviderFactory.make
    ]

    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService {
        if let factory = registry[config.name] {
            return factory(config, apiKey)
        }
        return OpenAIProvider(
            baseURL: config.baseURL, apiKey: apiKey, name: config.name,
            headers: config.headers, toolResultFields: config.toolResultFields
        )
    }
}
