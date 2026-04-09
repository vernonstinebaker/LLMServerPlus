import Foundation
import Inference
import LLMServerModels
@testable import ServerCore
import Testing

struct LLMServerReloadTests {
    @Test("applyReload updates currentConfig")
    func applyReloadUpdatesCurrentConfig() async throws {
        let initialConfig = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let service = StubReloadModelService()
        let server = LLMServer(config: initialConfig, modelService: service)
        let boundPort = try await server.start()

        let updatedConfig = ServerConfig(port: boundPort, listenHost: "127.0.0.1")
        await server.applyReload(config: updatedConfig, mcpService: nil as (any MCPService)?)

        let configAfter = await server.currentConfig
        #expect(configAfter.port == boundPort)

        try await server.stop()
    }

    @Test("applyReload replaces model service for new connections")
    func applyReloadReplacesModelService() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let initialService = StubReloadModelService(tag: "initial")
        let server = LLMServer(config: config, modelService: initialService)
        let boundPort = try await server.start()

        let updatedService = StubReloadModelService(tag: "updated")
        let updatedConfig = ServerConfig(port: boundPort, listenHost: "127.0.0.1")
        await server.applyReload(
            config: updatedConfig,
            mcpService: nil as (any MCPService)?,
            modelService: updatedService
        )

        let serviceTag = await server.currentModelServiceTag
        #expect(serviceTag == "updated")

        try await server.stop()
    }

    @Test("applyReload preserves bound port and listenHost regardless of new config values")
    func applyReloadPreservesBoundPortAndHost() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let service = StubReloadModelService()
        let server = LLMServer(config: config, modelService: service)
        let boundPort = try await server.start()

        let newConfigWithDifferentPort = ServerConfig(port: 9999, listenHost: "0.0.0.0")
        await server.applyReload(config: newConfigWithDifferentPort, mcpService: nil as (any MCPService)?)

        let configAfter = await server.currentConfig
        #expect(configAfter.port == boundPort)
        #expect(configAfter.listenHost == "127.0.0.1")

        try await server.stop()
    }

    @Test("modelServiceFactory is called by applyConfig when providers change")
    func modelServiceFactoryCalledOnApplyConfig() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let initialService = StubReloadModelService(tag: "initial")
        let factoryService = StubReloadModelService(tag: "factory-built")
        let factoryCalled = ActorBool()
        let factory: @Sendable (ServerConfig) async -> any ModelService = { _ in
            await factoryCalled.set(true)
            return factoryService
        }
        let server = LLMServer(
            config: config,
            modelService: initialService,
            modelServiceFactory: factory,
            persist: { _ in }
        )
        let boundPort = try await server.start()

        let provider = RemoteProviderConfig(name: "test-provider", baseURL: "https://example.com", apiKey: "key")
        let updatedConfig = ServerConfig(port: boundPort, listenHost: "127.0.0.1", providers: [provider])
        _ = try await server.applyConfig(updatedConfig)

        let wasCalled = await factoryCalled.value
        #expect(wasCalled)
        let serviceTag = await server.currentModelServiceTag
        #expect(serviceTag == "factory-built")

        try await server.stop()
    }

    @Test("remoteModelListerFactory is called by applyConfig and updates remoteModelLister")
    func remoteModelListerFactoryCalledOnApplyConfig() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let initialService = StubReloadModelService(tag: "initial")
        let factoryCalled = ActorBool()
        let listerFactory: @Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]) = { _ in
            await factoryCalled.set(true)
            return { [ModelInfo(id: "factory-model", name: "Factory Model", path: "", sizeBytes: 0)] }
        }
        let server = LLMServer(
            config: config,
            modelService: initialService,
            remoteModelListerFactory: listerFactory,
            persist: { _ in }
        )
        let boundPort = try await server.start()

        let provider = RemoteProviderConfig(name: "test-provider", baseURL: "https://example.com", apiKey: "key")
        let updatedConfig = ServerConfig(port: boundPort, listenHost: "127.0.0.1", providers: [provider])
        _ = try await server.applyConfig(updatedConfig)

        let wasCalled = await factoryCalled.value
        #expect(wasCalled)

        try await server.stop()
    }

    @Test("applyConfig with changed maxConcurrentInferenceSlots replaces the service instance")
    func applyConfigReplacesConcurrentService() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let initialService = StubReloadModelService(tag: "initial")
        let factoryService = StubReloadModelService(tag: "concurrent-built")
        let factoryCalled = ActorBool()
        let factory: @Sendable (ServerConfig) async -> any ModelService = { _ in
            await factoryCalled.set(true)
            return factoryService
        }
        let server = LLMServer(
            config: config,
            modelService: initialService,
            modelServiceFactory: factory,
            persist: { _ in }
        )
        let boundPort = try await server.start()

        let updatedConfig = ServerConfig(
            port: boundPort,
            listenHost: "127.0.0.1",
            maxConcurrentInferenceSlots: 4
        )
        _ = try await server.applyConfig(updatedConfig)

        let wasCalled = await factoryCalled.value
        #expect(wasCalled, "modelServiceFactory must be called when maxConcurrentInferenceSlots changes")
        let serviceTag = await server.currentModelServiceTag
        #expect(serviceTag == "concurrent-built")

        try await server.stop()
    }

    @Test("mcpServiceFactory is called by applyConfig when MCP enabled changes")
    func mcpServiceFactoryCalledOnApplyConfig() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1", mcpEnabled: false)
        let initialService = StubReloadModelService()
        let initialMCPService: MCPServiceManager? = nil
        let factoryCalled = ActorBool()
        let factory: @Sendable (ServerConfig) async -> (any MCPService)? = { newConfig in
            await factoryCalled.set(true)
            return newConfig.mcpEnabled
                ? MCPServiceManager(configuredServers: newConfig.mcpServers)
                : nil
        }
        let server = LLMServer(
            config: config,
            modelService: initialService,
            mcpService: initialMCPService,
            mcpServiceFactory: factory,
            persist: { _ in }
        )
        let boundPort = try await server.start()

        let updatedConfig = ServerConfig(
            port: boundPort,
            listenHost: "127.0.0.1",
            mcpEnabled: true,
            mcpServers: [MCPServerConfig(name: "test-mcp", transport: .stdio, command: "echo")]
        )
        _ = try await server.applyConfig(updatedConfig)

        let wasCalled = await factoryCalled.value
        #expect(wasCalled, "mcpServiceFactory must be called when MCP enabled changes")
        #expect(await server.currentMCPService != nil, "MCP service should be created when enabled")

        // Test disabling MCP
        let disabledConfig = ServerConfig(
            port: boundPort,
            listenHost: "127.0.0.1",
            mcpEnabled: false,
            mcpServers: [MCPServerConfig(name: "test-mcp", transport: .stdio, command: "echo")]
        )
        _ = try await server.applyConfig(disabledConfig)

        #expect(await server.currentMCPService == nil, "MCP service should be nil when disabled")

        try await server.stop()
    }
}

private actor StubReloadModelService: ModelService, TaggedModelService {
    let tag: String
    init(tag: String = "default") {
        self.tag = tag
    }

    func listModels() async -> [ModelInfo] {
        []
    }

    func queueDepth() async -> Int {
        0
    }

    func activeSlotCount() async -> Int {
        0
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        throw StubReloadError.notImplemented
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        throw StubReloadError.notImplemented
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        throw StubReloadError.notImplemented
    }

    func streamChat(request: OpenAIModels
        .ChatCompletionRequest) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        throw StubReloadError.notImplemented
    }

    func streamNormalizedEvents(request: OpenAIModels
        .ChatCompletionRequest) async throws
        -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
        throw StubReloadError.notImplemented
    }

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws
        -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
        throw StubReloadError.notImplemented
    }
}

private enum StubReloadError: Error { case notImplemented }

private actor ActorBool {
    private(set) var value = false
    func set(_ v: Bool) {
        value = v
    }
}
