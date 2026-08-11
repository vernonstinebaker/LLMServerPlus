import Foundation
import LLMServerModels
import Testing

struct RemoteProviderConfigTests {
    @Test("inline api key resolves directly")
    func inlineAPIKeyResolvesDirectly() {
        let config = RemoteProviderConfig.custom(
            name: "openrouter",
            baseURL: "https://openrouter.ai/api/v1",
            apiKey: "secret"
        )

        #expect(config.resolvedAPIKey(environment: [:]) == "secret")
    }

    @Test("api keys trim surrounding whitespace and fall back when empty")
    func apiKeysNormalizeWhitespace() {
        let padded = RemoteProviderConfig.custom(
            name: "minimax",
            baseURL: "https://example.com/v1",
            apiKey: "  secret\n"
        )
        let fallback = RemoteProviderConfig.custom(
            name: "minimax",
            baseURL: "https://example.com/v1",
            apiKey: " \t",
            apiKeyEnvironmentVariable: "MINIMAX_API_KEY"
        )

        #expect(padded.resolvedAPIKey(environment: [:]) == "secret")
        #expect(fallback.resolvedAPIKey(environment: ["MINIMAX_API_KEY": " env-secret "]) == "env-secret")
    }

    @Test("environment api key resolves when inline key absent")
    func environmentAPIKeyResolves() {
        let config = RemoteProviderConfig.custom(
            name: "openrouter",
            baseURL: "https://openrouter.ai/api/v1",
            apiKeyEnvironmentVariable: "OPENROUTER_API_KEY"
        )

        #expect(config.resolvedAPIKey(environment: ["OPENROUTER_API_KEY": "env-secret"]) == "env-secret")
    }

    @Test("inline api key overrides environment variable")
    func inlineAPIKeyOverridesEnvironment() {
        let config = RemoteProviderConfig.custom(
            name: "openrouter",
            baseURL: "https://openrouter.ai/api/v1",
            apiKey: "inline-secret",
            apiKeyEnvironmentVariable: "OPENROUTER_API_KEY"
        )

        #expect(config.resolvedAPIKey(environment: ["OPENROUTER_API_KEY": "env-secret"]) == "inline-secret")
    }

    @Test("env dict value is used when inline key absent")
    func envDictValueResolvesDirectly() {
        let config = RemoteProviderConfig.custom(
            name: "openrouter",
            baseURL: "https://openrouter.ai/api/v1",
            env: ["OPENROUTER_API_KEY": "dict-secret"]
        )

        #expect(config.resolvedAPIKey(environment: [:]) == "dict-secret")
    }

    @Test("env dict key is looked up in system environment when value is empty")
    func envDictKeyLookupsSystemEnv() {
        let config = RemoteProviderConfig.custom(
            name: "openrouter",
            baseURL: "https://openrouter.ai/api/v1",
            env: ["OPENROUTER_API_KEY": ""]
        )

        #expect(config.resolvedAPIKey(environment: ["OPENROUTER_API_KEY": "system-secret"]) == "system-secret")
    }

    @Test("inline apiKey takes precedence over env dict")
    func inlineAPIKeyTakesPrecedenceOverEnvDict() {
        let config = RemoteProviderConfig.custom(
            name: "openrouter",
            baseURL: "https://openrouter.ai/api/v1",
            apiKey: "inline-secret",
            env: ["OPENROUTER_API_KEY": "dict-secret"]
        )

        #expect(config.resolvedAPIKey(environment: [:]) == "inline-secret")
    }
}
