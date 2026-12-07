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

    @Test("headers decode to an empty map when absent")
    func headersDefaultToEmpty() throws {
        let json = Data(#"{"name":"openai","baseURL":"https://api.openai.com/v1"}"#.utf8)
        let config = try JSONDecoder().decode(RemoteProviderConfig.self, from: json)
        #expect(config.headers.isEmpty)
    }

    @Test("headers round-trip through Codable")
    func headersRoundTrip() throws {
        let config = RemoteProviderConfig.custom(
            name: "OpenCode Go",
            baseURL: "https://opencode.ai/inference/go/v1",
            apiKey: "oc_sk_test",
            headers: ["x-opencode-session": "llmserverplus", "X-Custom": "value"]
        )
        let decoded = try JSONDecoder().decode(
            RemoteProviderConfig.self,
            from: JSONEncoder().encode(config)
        )
        #expect(decoded.headers == config.headers)
    }

    @Test("redacted hides stored header values but keeps keys")
    func redactedHidesHeaderValues() {
        let config = RemoteProviderConfig.custom(
            name: "OpenCode Go",
            baseURL: "https://opencode.ai/inference/go/v1",
            apiKey: "oc_sk_test",
            headers: ["x-opencode-session": "llmserverplus"]
        )
        let redacted = config.redacted()
        #expect(redacted.headers == ["x-opencode-session": ""])
        #expect(redacted.apiKey == nil)
        #expect(redacted.hasInlineAPIKey)
    }

    @Test("upsert keeps stored headers when the incoming map is empty")
    func mergingKeepsStoredHeadersWhenIncomingEmpty() {
        let existing = RemoteProviderConfig.custom(
            name: "OpenCode Go",
            baseURL: "https://opencode.ai/inference/go/v1",
            apiKey: "stored-key",
            headers: ["x-opencode-session": "stored-session"]
        )
        let incoming = RemoteProviderConfig(
            name: "OpenCode Go",
            baseURL: "https://opencode.ai/inference/go/v1",
            apiKey: nil,
            env: [:],
            headers: [:]
        )
        let merged = incoming.mergingSecrets(from: existing)
        #expect(merged.headers == ["x-opencode-session": "stored-session"])
        #expect(merged.apiKey == "stored-key")
    }

    @Test("upsert inherits stored values for empty header entries")
    func mergingInheritsEmptyHeaderValues() {
        let existing = RemoteProviderConfig.custom(
            name: "OpenCode Go",
            baseURL: "https://opencode.ai/inference/go/v1",
            apiKey: "stored-key",
            headers: ["x-opencode-session": "stored-session", "X-Old": "old"]
        )
        let incoming = RemoteProviderConfig(
            name: "OpenCode Go",
            baseURL: "https://opencode.ai/inference/go/v1",
            headers: ["x-opencode-session": "", "X-New": "new"]
        )
        let merged = incoming.mergingSecrets(from: existing)
        #expect(merged.headers == ["x-opencode-session": "stored-session", "X-New": "new"])
    }

    @Test("toolResultFields defaults to an empty map")
    func toolResultFieldsDefaultToEmpty() throws {
        let json = Data(#"{"name":"OpenCode Go","baseURL":"https://example.com/v1"}"#.utf8)
        let config = try JSONCoding.decode(RemoteProviderConfig.self, from: json)
        #expect(config.toolResultFields.isEmpty)
    }

    @Test("toolResultFields round-trips and survives redaction")
    func toolResultFieldsRoundTrip() throws {
        let config = RemoteProviderConfig(
            name: "OpenCode Go",
            baseURL: "https://example.com/v1",
            apiKey: "secret",
            toolResultFields: ["subq-savant-1.4-free": .output]
        )
        let decoded = try JSONCoding.decode(
            RemoteProviderConfig.self, from: JSONCoding.encode(config)
        )
        #expect(decoded.toolResultFields == ["subq-savant-1.4-free": .output])
        #expect(config.redacted().toolResultFields == ["subq-savant-1.4-free": .output])
        #expect(config.mergingSecrets(from: nil).toolResultFields == ["subq-savant-1.4-free": .output])
    }
}
