import Foundation
import LLMServerModels
import ServerCore
import Testing

struct ServerLifecycleTests {
    @Test("server starts and stops on ephemeral port")
    func serverStartsAndStops() async throws {
        let config = ServerConfig(port: 0)
        let server = LLMServer(config: config, modelService: IntegrationModelService(), persist: { _ in })

        let port = try await server.start()
        #expect(port > 0)
        #expect(await server.isRunning)

        try await server.stop()
        #expect(await !(server.isRunning))
    }
}

private struct IntegrationModelService: ModelService {
    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "integration-response",
            created: 0,
            model: request.model,
            choices: [.init(index: 0, message: .init(role: "assistant", content: .text("ok")), finishReason: "stop")]
        )
    }

    func streamChat(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        AsyncThrowingStream { continuation in continuation.finish() }
    }
}
