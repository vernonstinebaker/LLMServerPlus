public protocol ModelService: Sendable {
    func listModels() async -> [ModelInfo]
    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse
    func completeChat(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws
        -> OpenAIModels.ChatCompletionResponse
    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    func streamChat(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    func streamNormalizedEvents(request: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    func streamNormalizedEvents(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws
        -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    func queueDepth() async -> Int
    func activeSlotCount() async -> Int
    func queueCapacity() async -> Int
    func slotCapacity() async -> Int
    func prefixCacheStats() async -> PrefixCacheStats
}

public extension ModelService {
    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        try await completeChat(request: request)
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request)
    }

    func streamNormalizedEvents(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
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

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        try await streamNormalizedEvents(request: request)
    }

    func queueDepth() async -> Int {
        0
    }

    func activeSlotCount() async -> Int {
        0
    }

    func queueCapacity() async -> Int {
        0
    }

    func slotCapacity() async -> Int {
        0
    }

    func prefixCacheStats() async -> PrefixCacheStats {
        PrefixCacheStats()
    }
}
