public protocol ModelService: Sendable {
    func listModels() async -> [ModelInfo]
    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse
    func completeChat(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws -> OpenAIModels.ChatCompletionResponse
    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    func streamChat(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    func streamNormalizedEvents(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    func streamNormalizedEvents(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    func queueDepth() async -> Int
    func activeSlotCount() async -> Int
}

extension ModelService {
    public func completeChat(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws -> OpenAIModels.ChatCompletionResponse {
        try await completeChat(request: request)
    }

    public func streamChat(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request)
    }

    public func streamNormalizedEvents(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        let chunks = try await streamChat(request: request)
        return AsyncThrowingStream { continuation in
            Task {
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
        }
    }

    public func streamNormalizedEvents(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        try await streamNormalizedEvents(request: request)
    }

    public func queueDepth() async -> Int { 0 }
    public func activeSlotCount() async -> Int { 0 }
}
