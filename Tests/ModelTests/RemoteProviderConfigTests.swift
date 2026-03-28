import Foundation
import Testing
import LLMServerModels

@Suite("RemoteProviderConfig Tests")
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
}
