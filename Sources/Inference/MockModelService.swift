import Foundation
import LLMServerModels

public struct MockModelService: ModelService {
    private let models: [ModelInfo]

    public init(models: [ModelInfo] = []) {
        self.models = models
    }

    public func listModels() async -> [ModelInfo] {
        models
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        let message = OpenAIModels.ChatMessage(
            role: "assistant",
            content: .text("This is a mock response. Inference is not yet implemented (Phase 4).")
        )
        return OpenAIModels.ChatCompletionResponse(
            id: "mock-\(UUID().uuidString)",
            object: "chat.completion",
            created: Int64(Date().timeIntervalSince1970),
            model: request.model,
            choices: [OpenAIModels.Choice(index: 0, message: message, finishReason: "stop")],
            usage: OpenAIModels.Usage(promptTokens: 0, completionTokens: 0, totalTokens: 0)
        )
    }

    public func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in
            let chunk = OpenAIModels.ChatCompletionChunk(
                id: "mock-\(UUID().uuidString)",
                object: "chat.completion.chunk",
                created: Int64(Date().timeIntervalSince1970),
                model: request.model,
                choices: [OpenAIModels.ChunkChoice(
                    index: 0,
                    delta: OpenAIModels.Delta(role: nil, content: "Mock streaming not implemented yet.", toolCalls: nil),
                    finishReason: "stop"
                )]
            )
            continuation.yield(chunk)
            continuation.finish()
        }
    }
}
