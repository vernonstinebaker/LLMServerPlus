import Foundation
@testable import Inference
import LLMServerModels
import MCP
@testable import ServerCore
import Testing

struct LLMServerReloadTests {
    @Test("applyReload updates currentConfig")
    func applyReloadUpdatesCurrentConfig() async throws {
        let initialConfig = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let service = StubReloadModelService()
        let server = LLMServer(config: initialConfig, modelService: service, persist: { _ in })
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
        let server = LLMServer(config: config, modelService: initialService, persist: { _ in })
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
        let server = LLMServer(config: config, modelService: service, persist: { _ in })
        let boundPort = try await server.start()

        let newConfigWithDifferentPort = ServerConfig(port: 9999, listenHost: "0.0.0.0")
        await server.applyReload(config: newConfigWithDifferentPort, mcpService: nil as (any MCPService)?)

        let configAfter = await server.currentConfig
        #expect(configAfter.port == boundPort)
        #expect(configAfter.listenHost == "127.0.0.1")

        try await server.stop()
    }

    @Test("applyReload stops the previous MCP service before replacing it")
    func applyReloadStopsPreviousMCPService() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1", mcpEnabled: true)
        let initialService = StubReloadModelService()
        let previousMCPService = StubReloadMCPService()
        let replacementMCPService = StubReloadMCPService()
        let server = LLMServer(
            config: config,
            modelService: initialService,
            mcpService: previousMCPService,
            persist: { _ in }
        )
        let boundPort = try await server.start()

        let updatedConfig = ServerConfig(port: boundPort, listenHost: "127.0.0.1", mcpEnabled: true)
        await server.applyReload(config: updatedConfig, mcpService: replacementMCPService)

        #expect(await previousMCPService.stopCount == 1)
        #expect(await replacementMCPService.startCount == 1)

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
        let enabledHealth = try await fetchMCPServerHealth(serverName: "test-mcp", port: boundPort)
        #expect(enabledHealth.statusCode == 200, "MCP service should be created when enabled")

        // Test disabling MCP
        let disabledConfig = ServerConfig(
            port: boundPort,
            listenHost: "127.0.0.1",
            mcpEnabled: false,
            mcpServers: [MCPServerConfig(name: "test-mcp", transport: .stdio, command: "echo")]
        )
        _ = try await server.applyConfig(disabledConfig)

        let disabledHealth = try await fetchMCPServerHealth(serverName: "test-mcp", port: boundPort)
        #expect(disabledHealth.statusCode == 404, "MCP service should be nil when disabled")

        try await server.stop()
    }

    @Test("applyConfig stops the previous MCP service when MCP is disabled")
    func applyConfigStopsPreviousMCPServiceWhenDisabled() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1", mcpEnabled: true)
        let initialService = StubReloadModelService()
        let initialMCPService = StubReloadMCPService()
        let server = LLMServer(
            config: config,
            modelService: initialService,
            mcpService: initialMCPService,
            mcpServiceFactory: { newConfig in
                newConfig.mcpEnabled ? StubReloadMCPService() : nil
            },
            persist: { _ in }
        )
        let boundPort = try await server.start()

        let disabledConfig = ServerConfig(port: boundPort, listenHost: "127.0.0.1", mcpEnabled: false)
        _ = try await server.applyConfig(disabledConfig)

        #expect(await initialMCPService.stopCount == 1)
        let disabledHealth = try await fetchMCPServerHealth(serverName: "test-mcp", port: boundPort)
        #expect(disabledHealth.statusCode == 404)

        try await server.stop()
    }
}

private func fetchMCPServerHealth(serverName: String, port: Int) async throws -> HTTPURLResponse {
    let url = URL(string: "http://127.0.0.1:\(port)/mcp/servers/\(serverName)/health")!
    let (_, response) = try await URLSession.shared.data(from: url)
    return try #require(response as? HTTPURLResponse)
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

private actor StubReloadMCPService: MCPService {
    private(set) var startCount = 0
    private(set) var stopCount = 0

    func status() async throws -> MCPStatusResponse {
        MCPStatusResponse(servers: [])
    }

    func serverStatus(name: String) async -> MCPServerSummary? {
        nil
    }

    func listTools() async throws -> MCPToolsResponse {
        MCPToolsResponse(servers: [], tools: [])
    }

    func listToolsForServer(_: String) async throws -> MCPServerSummary {
        MCPServerSummary(id: UUID(), name: "stub", connected: false, toolCount: 0, lastError: nil, tools: [])
    }

    func searchTools(query: String, limit: Int, server: String?) async throws -> MCPToolSearchResponse {
        MCPToolSearchResponse(query: query, results: [])
    }

    func callTool(name _: String, arguments _: JSONValue?) async throws -> MCPCallResponse {
        MCPCallResponse(content: [], isError: false)
    }

    func startProxyServer() async throws {
        startCount += 1
    }

    func stopProxyServer() async {
        stopCount += 1
    }

    func handleProxyRequest(
        method _: String,
        path _: String,
        headers _: [String: String],
        body _: Data?
    ) async -> HTTPResponse? {
        nil
    }
}

private enum StubReloadError: Error { case notImplemented }

private actor ActorBool {
    private(set) var value = false
    func set(_ v: Bool) {
        value = v
    }
}
