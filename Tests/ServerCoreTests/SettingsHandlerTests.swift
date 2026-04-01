import Testing
import Foundation
import NIOCore
import NIOEmbedded
import NIOHTTP1
import LLMServerModels
import Inference
@testable import ServerCore

@Suite("SettingsHandler Tests")
struct SettingsHandlerTests {

    @Test("GET settings returns current config as JSON")
    func getSettingsReturnsConfig() async {
        let config = ServerConfig(
            port: 5801,
            modelsDirectory: "/tmp/models",
            authToken: nil,
            allowedOrigins: ["*"],
            trustLoopback: true,
            listenHost: "127.0.0.1",
            mcpEnabled: false,
            relayEnabled: false
        )
        let handler = SettingsHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, body) = await handler.handleGet()
        #expect(status.code == 200)
        #expect(body.contains("5801"))
        #expect(body.contains("/tmp/models"))
    }

    @Test("GET settings body is valid JSON")
    func getSettingsBodyIsJSON() async {
        let config = ServerConfig()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { _ in config })
        let (_, body) = await handler.handleGet()
        let data = body.data(using: .utf8)!
        let obj = try? JSONSerialization.jsonObject(with: data)
        #expect(obj != nil)
    }

    @Test("GET settings does not include providers array")
    func getSettingsExcludesProviders() async {
        let config = ServerConfig(providers: [
            RemoteProviderConfig(name: "openai", baseURL: "https://api.openai.com")
        ])
        let handler = SettingsHandler(currentConfig: { config }, mutate: { _ in config })
        let (_, body) = await handler.handleGet()
        #expect(!body.contains("openai"))
    }

    @Test("GET settings does not include mcpServers array")
    func getSettingsExcludesMCPServers() async {
        let server = MCPServerConfig(
            name: "my-mcp",
            transport: .streamableHTTP,
            url: "http://localhost:9000"
        )
        let config = ServerConfig(mcpServers: [server])
        let handler = SettingsHandler(currentConfig: { config }, mutate: { _ in config })
        let (_, body) = await handler.handleGet()
        #expect(!body.contains("my-mcp"))
    }

    @Test("PUT settings with valid body calls mutate and returns 200")
    func putSettingsCallsMutate() async {
        let config = ServerConfig(port: 5801)
        let spy = ConfigSpy()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let body = #"{"port":5802,"modelsDirectory":"/tmp","allowedOrigins":["*"],"trustLoopback":true,"listenHost":"127.0.0.1","mcpEnabled":false,"relayEnabled":false,"logLevel":"info"}"#
        let (status, _) = await handler.handlePut(body: body.data(using: .utf8))
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received != nil)
    }

    @Test("PUT settings with nil body returns 400")
    func putSettingsNilBodyReturns400() async {
        let config = ServerConfig()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, _) = await handler.handlePut(body: nil)
        #expect(status.code == 400)
    }

    @Test("PUT settings with invalid JSON returns 400")
    func putSettingsInvalidJSONReturns400() async {
        let config = ServerConfig()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, _) = await handler.handlePut(body: "not json".data(using: .utf8))
        #expect(status.code == 400)
    }

    @Test("PATCH settings merges fields and returns 200")
    func patchSettingsMergesFields() async {
        let config = ServerConfig(port: 5801, mcpEnabled: false)
        let spy = ConfigSpy()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let patch = #"{"mcpEnabled":true}"#
        let (status, _) = await handler.handlePatch(body: patch.data(using: .utf8))
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.mcpEnabled == true)
        #expect(received?.port == 5801)
    }

    @Test("PATCH settings with nil body returns 400")
    func patchSettingsNilBodyReturns400() async {
        let config = ServerConfig()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, _) = await handler.handlePatch(body: nil)
        #expect(status.code == 400)
    }

    @Test("GET settings includes maxConcurrentInferenceSlots and maxInferenceQueueDepth")
    func settingsIncludesConcurrencyFields() async {
        let config = ServerConfig(maxConcurrentInferenceSlots: 3, maxInferenceQueueDepth: 20)
        let handler = SettingsHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, body) = await handler.handleGet()
        #expect(status.code == 200)
        #expect(body.contains("maxConcurrentInferenceSlots"))
        #expect(body.contains("maxInferenceQueueDepth"))
    }

    @Test("PATCH settings updates maxConcurrentInferenceSlots")
    func patchSettingsUpdatesConcurrency() async {
        let config = ServerConfig(maxConcurrentInferenceSlots: 1, maxInferenceQueueDepth: 10)
        let spy = ConfigSpy()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let patch = #"{"maxConcurrentInferenceSlots":4}"#
        let (status, _) = await handler.handlePatch(body: patch.data(using: .utf8))
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.maxConcurrentInferenceSlots == 4)
        #expect(received?.maxInferenceQueueDepth == 10)
    }
}

private actor ConfigSpy {
    private(set) var received: ServerConfig?
    func record(_ config: ServerConfig) { received = config }
}
