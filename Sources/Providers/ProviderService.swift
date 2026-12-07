import LLMServerModels

public protocol ProviderService: Sendable {
    func listModels() async throws -> [ModelInfo]
    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse
    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    func streamNormalizedEvents(request: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<NormalizedStreamEvent, Error>
}

public extension ProviderService {
    func streamNormalizedEvents(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        let chunks = try await streamChat(request: request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await chunk in chunks {
                        guard let choice = chunk.choices.first else { continue }
                        if let text = choice.delta.content, !text.isEmpty {
                            continuation.yield(.content(text))
                        }
                        if let reason = choice.finishReason {
                            continuation.yield(.finish(reason: reason))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
