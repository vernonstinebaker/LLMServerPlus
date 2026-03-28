import Testing
import Foundation
import LLMServerModels

@Suite("ServerConfig Tests")
struct ServerConfigTests {
    private func makeUniqueConfigPath() -> String {
        NSTemporaryDirectory() + "llmserverplus-config-\(UUID().uuidString).json"
    }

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
        #expect(config.mcpServers.isEmpty)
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
            mcpServers: [.init(name: "playwright", transport: .streamableHTTP, url: "http://vdsmini:8931/mcp")],
            relayEnabled: true
        )
        #expect(config.port == 8080)
        #expect(config.modelsDirectory == "/custom/path")
        #expect(config.authToken == "secret")
        #expect(config.allowedOrigins == ["https://example.com"])
        #expect(config.trustLoopback == false)
        #expect(config.mcpEnabled == true)
        #expect(config.mcpServers.count == 1)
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
            mcpEnabled: true,
            mcpServers: [.init(name: "webdav", transport: .stdio, command: "/Users/vds/bin/webdav-mcp")],
            relayEnabled: false
        )
        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.port == 9090)
        #expect(decoded.modelsDirectory == "/test")
        #expect(decoded.authToken == "tok")
        #expect(decoded.allowedOrigins == ["*"])
        #expect(decoded.mcpEnabled == true)
        #expect(decoded.mcpServers.count == 1)
    }

    @Test("with() returns new instance with changed values")
    func withBuilder() {
        let config = ServerConfig(port: ServerConfig.defaultPort, modelsDirectory: "/a")
        let modified = config.with(port: 8080, modelsDirectory: "/b")
        #expect(modified.port == 8080)
        #expect(modified.modelsDirectory == "/b")
        #expect(config.port == ServerConfig.defaultPort)
        #expect(config.modelsDirectory == "/a")
    }

    @Test("load() returns default when no config file exists")
    func loadDefault() {
        let result = ServerConfig.load()
        switch result {
        case .success(let config):
            #expect(config.port == ServerConfig.defaultPort)
        case .failure(let error):
            Issue.record("Expected success, got \(error)")
        }
    }

    @Test("save and load round-trip through config file")
    func saveAndLoadRoundTrip() throws {
        let configPath = makeUniqueConfigPath()

        defer {
            try? FileManager.default.removeItem(atPath: configPath)
        }

        let config = ServerConfig(
            port: 8081,
            modelsDirectory: "/tmp/models",
            authToken: "secret",
            allowedOrigins: ["https://example.com"],
            trustLoopback: false,
            mcpEnabled: true,
            mcpServers: [.init(name: "playwright", transport: .streamableHTTP, url: "http://vdsmini:8931/mcp")],
            providers: [.custom(name: "openai", baseURL: "https://api.openai.com/v1")]
        )

        try config.save(to: configPath)
        let loaded = try ServerConfig.load(from: configPath).get()

        #expect(loaded.port == config.port)
        #expect(loaded.modelsDirectory == config.modelsDirectory)
        #expect(loaded.authToken == config.authToken)
        #expect(loaded.allowedOrigins == config.allowedOrigins)
        #expect(loaded.mcpEnabled == true)
        #expect(loaded.mcpServers == config.mcpServers)
        #expect(loaded.providers == config.providers)
    }
}
