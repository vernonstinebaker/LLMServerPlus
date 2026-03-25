import Foundation
import LLMServerModels
import Inference

struct MockModelService: ModelService {
    private let models: [ModelInfo]

    init(models: [ModelInfo] = []) {
        self.models = models
    }

    func listModels() async -> [ModelInfo] {
        models
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        let message = OpenAIModels.ChatMessage(
            role: "assistant",
            content: .text("Mock response.")
        )
        return OpenAIModels.ChatCompletionResponse(
            id: "mock-\(UUID().uuidString)",
            created: Int64(Date().timeIntervalSince1970),
            model: request.model,
            choices: [OpenAIModels.Choice(index: 0, message: message, finishReason: "stop")]
        )
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in
            let chunk = OpenAIModels.ChatCompletionChunk(
                id: "mock-\(UUID().uuidString)",
                created: Int64(Date().timeIntervalSince1970),
                model: request.model,
                choices: [OpenAIModels.ChunkChoice(
                    index: 0,
                    delta: OpenAIModels.Delta(content: "Mock."),
                    finishReason: "stop"
                )]
            )
            continuation.yield(chunk)
            continuation.finish()
        }
    }
}
