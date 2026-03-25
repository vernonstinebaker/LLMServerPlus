import Foundation
import LLMServerModels
import Inference

public final class StubModelService: ModelService, @unchecked Sendable {
    private let discovery: ModelDiscovery
    private let modelsDirectory: String

    public init(modelsDirectory: String) {
        self.discovery = ModelDiscovery()
        self.modelsDirectory = modelsDirectory
    }

    public func listModels() async -> [ModelInfo] {
        discovery.scanModels(at: modelsDirectory)
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        let message = OpenAIModels.ChatMessage(
            role: "assistant",
            content: .text("Local inference not yet implemented (Phase 4). Model: \(request.model)")
        )
        return OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-\(UUID().uuidString.prefix(8))",
            created: Int64(Date().timeIntervalSince1970),
            model: request.model,
            choices: [OpenAIModels.Choice(index: 0, message: message, finishReason: "stop")],
            usage: OpenAIModels.Usage(promptTokens: 0, completionTokens: 0, totalTokens: 0)
        )
    }

    public func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in
            let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
            let created = Int64(Date().timeIntervalSince1970)

            let roleChunk = OpenAIModels.ChatCompletionChunk(
                id: id, created: created, model: request.model,
                choices: [OpenAIModels.ChunkChoice(
                    index: 0,
                    delta: OpenAIModels.Delta(role: "assistant"),
                    finishReason: nil
                )]
            )
            continuation.yield(roleChunk)

            let contentChunk = OpenAIModels.ChatCompletionChunk(
                id: id, created: created, model: request.model,
                choices: [OpenAIModels.ChunkChoice(
                    index: 0,
                    delta: OpenAIModels.Delta(content: "Local inference not yet implemented (Phase 4)."),
                    finishReason: nil
                )]
            )
            continuation.yield(contentChunk)

            let finishChunk = OpenAIModels.ChatCompletionChunk(
                id: id, created: created, model: request.model,
                choices: [OpenAIModels.ChunkChoice(
                    index: 0,
                    delta: OpenAIModels.Delta(),
                    finishReason: "stop"
                )]
            )
            continuation.yield(finishChunk)
            continuation.finish()
        }
    }
}
