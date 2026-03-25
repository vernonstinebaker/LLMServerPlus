import Testing
import Foundation
import LLMServerModels

@Suite("ServerConfig Tests")
struct ServerConfigTests {
    @Test("Default values")
    func defaults() {
        // Use explicit models dir to avoid env var interference
        let config = ServerConfig(modelsDirectory: "/tmp/test-models")
        #expect(config.port == ServerConfig.defaultPort)
        #expect(config.modelsDirectory == "/tmp/test-models")
        #expect(config.authToken == nil)
        #expect(config.allowedOrigins == ["*"])
        #expect(config.trustLoopback == true)
        #expect(config.mcpEnabled == false)
        #expect(config.relayEnabled == false)
    }

    @Test("Custom initialization")
    func customInit() {
        let config = ServerConfig(
            port: 8080,
            modelsDirectory: "/custom/path",
            authToken: "secret",
            allowedOrigins: ["https://example.com"],
            trustLoopback: false,
            mcpEnabled: true,
            relayEnabled: true
        )
        #expect(config.port == 8080)
        #expect(config.modelsDirectory == "/custom/path")
        #expect(config.authToken == "secret")
        #expect(config.allowedOrigins == ["https://example.com"])
        #expect(config.trustLoopback == false)
        #expect(config.mcpEnabled == true)
        #expect(config.relayEnabled == true)
    }

    @Test("Config Codable round-trip")
    func codableRoundTrip() throws {
        let config = ServerConfig(
            port: 9090,
            modelsDirectory: "/test",
            authToken: "tok",
            allowedOrigins: ["*"],
            trustLoopback: true,
            mcpEnabled: false,
            relayEnabled: false
        )
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let data = try encoder.encode(config)
        let decoded = try decoder.decode(ServerConfig.self, from: data)
        #expect(decoded.port == config.port)
        #expect(decoded.modelsDirectory == config.modelsDirectory)
        #expect(decoded.authToken == config.authToken)
        #expect(decoded.allowedOrigins == config.allowedOrigins)
    }
}
