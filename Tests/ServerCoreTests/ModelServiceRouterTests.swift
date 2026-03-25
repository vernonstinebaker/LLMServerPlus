import Foundation
import Testing
import LLMServerModels
import Providers
@testable import ServerCore

@Suite("ModelServiceRouter Tests")
struct ModelServiceRouterTests {
    @Test("listModels merges local and remote models")
    func listModelsMergesSources() async {
        let local = TestModelService(models: [ModelInfo(id: "local/model", name: "model", path: "/tmp/model", sizeBytes: 1)])
        let remote = TestProviderService(models: [ModelInfo(id: "openai/gpt-4o", name: "gpt-4o", path: "", sizeBytes: 0)])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        let models = await router.listModels()

        #expect(models.map(\.id) == ["local/model", "openai/gpt-4o"])
    }

    @Test("completeChat routes provider models and strips prefix")
    func completeChatRoutesProvider() async throws {
        let local = TestModelService(models: [])
        let remote = TestProviderService(models: [])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        _ = try await router.completeChat(request: .init(
            model: "openai/gpt-4o",
            messages: [.init(role: "user", content: .text("Hello"))]
        ))

        let received = await remote.lastCompletedRequest
        #expect(received?.model == "gpt-4o")
    }

    @Test("completeChat keeps local model IDs unchanged")
    func completeChatUsesLocalService() async throws {
        let local = TestModelService(models: [])
        let remote = TestProviderService(models: [])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        _ = try await router.completeChat(request: .init(
            model: "mlx-community/test-model",
            messages: [.init(role: "user", content: .text("Hello"))]
        ))

        let localRequest = await local.lastCompletedRequest
        let remoteRequest = await remote.lastCompletedRequest
        #expect(localRequest?.model == "mlx-community/test-model")
        #expect(remoteRequest == nil)
    }
}

private actor TestModelService: ModelService {
    let models: [ModelInfo]
    var lastCompletedRequest: OpenAIModels.ChatCompletionRequest?

    init(models: [ModelInfo]) {
        self.models = models
    }

    func listModels() async -> [ModelInfo] {
        models
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        lastCompletedRequest = request
        return OpenAIModels.ChatCompletionResponse(
            id: "local-response",
            created: 0,
            model: request.model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: .init(role: "assistant", content: .text("ok")),
                finishReason: "stop"
            )]
        )
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }
}

private actor TestProviderService: ProviderService {
    let providerName = "openai"
    let models: [ModelInfo]
    var lastCompletedRequest: OpenAIModels.ChatCompletionRequest?

    init(models: [ModelInfo]) {
        self.models = models
    }

    func listModels() async throws -> [ModelInfo] {
        models
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        lastCompletedRequest = request
        return OpenAIModels.ChatCompletionResponse(
            id: "provider-response",
            created: 0,
            model: request.model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: .init(role: "assistant", content: .text("ok")),
                finishReason: "stop"
            )]
        )
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }
}
