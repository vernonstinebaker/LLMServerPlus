import LLMServerModels
import Providers

protocol ProviderFactory {
    static var providerTypeName: String { get }
    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService
}

enum OpenAIProviderFactory: ProviderFactory {
    static let providerTypeName = "openai"
    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService {
        OpenAIProvider(baseURL: config.baseURL, apiKey: apiKey)
    }
}

enum GeminiProviderFactory: ProviderFactory {
    static let providerTypeName = "gemini"
    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService {
        GeminiProvider(baseURL: config.baseURL, apiKey: apiKey)
    }
}

enum AnthropicProviderFactory: ProviderFactory {
    static let providerTypeName = "anthropic"
    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService {
        AnthropicProvider(baseURL: config.baseURL, apiKey: apiKey)
    }
}

enum ProviderRegistry {
    private typealias MakeProvider = (RemoteProviderConfig, String) -> any ProviderService

    private nonisolated(unsafe) static let registry: [String: MakeProvider] = [
        OpenAIProviderFactory.providerTypeName: OpenAIProviderFactory.make,
        GeminiProviderFactory.providerTypeName: GeminiProviderFactory.make,
        AnthropicProviderFactory.providerTypeName: AnthropicProviderFactory.make,
    ]

    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService {
        if let factory = registry[config.name] {
            return factory(config, apiKey)
        }
        return OpenAIProvider(baseURL: config.baseURL, apiKey: apiKey, name: config.name)
    }
}
