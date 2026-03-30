import Testing
import Foundation
import LLMServerModels
import Inference
@testable import ServerCore

@Suite("LLMServer Hot Reload Tests")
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
        await server.applyReload(config: updatedConfig, mcpService: nil as (any MCPService)?, modelService: updatedService)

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
}

private actor StubReloadModelService: ModelService, TaggedModelService {
    let tag: String
    init(tag: String = "default") { self.tag = tag }
    func listModels() async -> [ModelInfo] { [] }
    func queueDepth() async -> Int { 0 }
    func activeSlotCount() async -> Int { 0 }
    func completeChat(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws -> OpenAIModels.ChatCompletionResponse { throw StubReloadError.notImplemented }
    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse { throw StubReloadError.notImplemented }
    func streamChat(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> { throw StubReloadError.notImplemented }
    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> { throw StubReloadError.notImplemented }
}

private enum StubReloadError: Error { case notImplemented }
