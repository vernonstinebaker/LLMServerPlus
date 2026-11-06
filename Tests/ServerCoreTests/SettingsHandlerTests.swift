import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOEmbedded
import NIOHTTP1
@testable import ServerCore
import Testing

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
            mcpEnabled: false
        )
        let handler = SettingsHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, body) = await handler.handleGet()
        #expect(status.code == 200)
        #expect(body.contains("5801"))
        #expect(body.contains("/tmp/models"))
    }

    @Test("GET settings body is valid JSON")
    func getSettingsBodyIsJSON() async throws {
        let config = ServerConfig()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { _ in config })
        let (_, body) = await handler.handleGet()
        let data = try #require(body.data(using: .utf8))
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
        let body = #"{"port":5802,"modelsDirectory":"/tmp","allowedOrigins":["*"],"trustLoopback":true,"listenHost":"127.0.0.1","mcpEnabled":false,"logLevel":"info"}"#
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
        let (status, _) = await handler.handlePut(body: Data("not json".utf8))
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

    @Test("GET settings includes local runtime override fields")
    func settingsIncludesLocalRuntimeOverrideFields() async {
        let config = ServerConfig(
            localTopP: 0.9,
            localKVBits: 8,
            localKVGroupSize: 64,
            localQuantizedKVStart: 512,
            localMaxKVSize: 8192,
            localPrefillStepSize: 1024,
            localWiredLimitMB: 4096
        )
        let handler = SettingsHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, body) = await handler.handleGet()
        #expect(status.code == 200)
        #expect(body.contains("localTopP"))
        #expect(body.contains("localKVBits"))
        #expect(body.contains("localKVGroupSize"))
        #expect(body.contains("localQuantizedKVStart"))
        #expect(body.contains("localMaxKVSize"))
        #expect(body.contains("localPrefillStepSize"))
        #expect(body.contains("localWiredLimitMB"))
    }

    @Test("PUT settings updates local runtime overrides")
    func putSettingsUpdatesLocalRuntimeOverrides() async {
        let config = ServerConfig(port: 5801)
        let spy = ConfigSpy()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let body = #"{"port":5802,"modelsDirectory":"/tmp","allowedOrigins":["*"],"trustLoopback":true,"listenHost":"127.0.0.1","mcpEnabled":false,"logLevel":"info","localTopP":0.88,"localKVBits":8,"localKVGroupSize":64,"localQuantizedKVStart":512,"localMaxKVSize":4096,"localPrefillStepSize":1024,"localWiredLimitMB":8192}"#
        let (status, _) = await handler.handlePut(body: body.data(using: .utf8))
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.localTopP == 0.88)
        #expect(received?.localKVBits == 8)
        #expect(received?.localKVGroupSize == 64)
        #expect(received?.localQuantizedKVStart == 512)
        #expect(received?.localMaxKVSize == 4096)
        #expect(received?.localPrefillStepSize == 1024)
        #expect(received?.localWiredLimitMB == 8192)
    }

    @Test("PATCH settings can clear local runtime overrides")
    func patchSettingsCanClearLocalRuntimeOverrides() async {
        let config = ServerConfig(localTopP: 0.9, localKVBits: 8)
        let spy = ConfigSpy()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let patch = #"{"localTopP":null,"localKVBits":null}"#
        let (status, _) = await handler.handlePatch(body: patch.data(using: .utf8))
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.localTopP == nil)
        #expect(received?.localKVBits == nil)
    }

    @Test("PATCH settings updates localWiredLimitMB")
    func patchSettingsUpdatesWiredLimit() async {
        let config = ServerConfig()
        let spy = ConfigSpy()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let patch = #"{"localWiredLimitMB":4096}"#
        let (status, _) = await handler.handlePatch(body: patch.data(using: .utf8))
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.localWiredLimitMB == 4096)
    }

    @Test("PATCH settings persists speculative profile and drafter mappings")
    func patchSettingsUpdatesSpeculativeDecoding() async throws {
        let config = ServerConfig()
        let spy = ConfigSpy()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let patch = #"{"speculativeDecodingProfile":"ddtree","draftModelPaths":{"org/target":"org/drafter"}}"#
        let (status, body) = await handler.handlePatch(body: patch.data(using: .utf8))

        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.speculativeDecodingProfile == .ddtree)
        #expect(received?.draftModelPaths == ["org/target": "org/drafter"])
        let dto = try JSONCoding.decode(SettingsDTO.self, from: #require(body.data(using: .utf8)))
        #expect(dto.speculativeDecodingProfile == .ddtree)
        #expect(dto.draftModelPaths == ["org/target": "org/drafter"])
    }

    @Test("PATCH settings can clear localWiredLimitMB by setting null")
    func patchSettingsCanClearWiredLimit() async {
        let config = ServerConfig(localWiredLimitMB: 4096)
        let spy = ConfigSpy()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let patch = #"{"localWiredLimitMB":null}"#
        let (status, _) = await handler.handlePatch(body: patch.data(using: .utf8))
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.localWiredLimitMB == nil)
    }

    @Test("PUT settings preserves providers from disk config")
    func putSettingsPreservesProvidersFromDisk() async {
        let provider = RemoteProviderConfig(name: "xiaome", baseURL: "https://example.com/v1")
        let diskConfig = ServerConfig(port: 5801, providers: [provider])
        let currentConfig = ServerConfig(port: 5801)
        let spy = ConfigSpy()
        let handler = SettingsHandler(
            currentConfig: { currentConfig },
            mutate: { new in await spy.record(new)
                return new
            },
            diskLoader: { diskConfig }
        )
        let body =
            #"{"port":5801,"modelsDirectory":"/tmp","allowedOrigins":["*"],"trustLoopback":true,"listenHost":"127.0.0.1","mcpEnabled":false,"logLevel":"info"}"#
        let (status, _) = await handler.handlePut(body: body.data(using: .utf8))
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.providers.count == 1)
        #expect(received?.providers.first?.name == "xiaome")
    }

    @Test("PATCH settings preserves providers from disk config")
    func patchSettingsPreservesProvidersFromDisk() async {
        let provider = RemoteProviderConfig(name: "xiaome", baseURL: "https://example.com/v1")
        let diskConfig = ServerConfig(port: 5801, providers: [provider])
        let currentConfig = ServerConfig(port: 5801)
        let spy = ConfigSpy()
        let handler = SettingsHandler(
            currentConfig: { currentConfig },
            mutate: { new in await spy.record(new)
                return new
            },
            diskLoader: { diskConfig }
        )
        let patch = #"{"mcpEnabled":true}"#
        let (status, _) = await handler.handlePatch(body: patch.data(using: .utf8))
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.providers.count == 1)
        #expect(received?.providers.first?.name == "xiaome")
        #expect(received?.mcpEnabled == true)
    }

    @Test("PATCH settings with escaped disk cache directory returns 400")
    func patchSettingsRejectsInvalidDiskCacheDirectory() async {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .path
        let config = ServerConfig(
            modelsDirectory: "/tmp/models",
            enableDiskCache: true,
            diskCacheDirectory: root + "/../outside"
        )
        let handler = SettingsHandler(currentConfig: { config }, mutate: { $0 })
        let patch = #"{"enableDiskCache":true,"diskCacheDirectory":"\#(root)/../outside"}"#
        let (status, body) = await handler.handlePatch(body: patch.data(using: .utf8))
        #expect(status.code == 400)
        #expect(body.contains("invalid disk cache directory"))
    }

    @Test("PATCH settings round-trips carried-session keys")
    func patchSettingsRoundTripsCarriedSessionKeys() async {
        let config = ServerConfig(modelsDirectory: "/tmp/models")
        let spy = ConfigSpy()
        let handler = SettingsHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        let patch =
            #"{"implicitSessionReuseFromUser":false,"implicitSessionReuseFromPrefix":true,"maxCarriedSessions":2}"#
        let (status, _) = await handler.handlePatch(body: patch.data(using: .utf8))
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.implicitSessionReuseFromUser == false)
        #expect(received?.implicitSessionReuseFromPrefix == true)
        #expect(received?.maxCarriedSessions == 2)

        guard let mutated = received else { return }
        let keepHandler = SettingsHandler(currentConfig: { mutated }, mutate: { new in
            await spy.record(new)
            return new
        })
        let keep = #"{"port":5802}"#
        let (keepStatus, _) = await keepHandler.handlePatch(body: keep.data(using: .utf8))
        #expect(keepStatus.code == 200)
        let kept = await spy.received
        #expect(kept?.implicitSessionReuseFromUser == false, "absent keys keep stored values")
        #expect(kept?.implicitSessionReuseFromPrefix == true)
        #expect(kept?.maxCarriedSessions == 2)
    }
}

private actor ConfigSpy {
    private(set) var received: ServerConfig?
    func record(_ config: ServerConfig) {
        received = config
    }
}
