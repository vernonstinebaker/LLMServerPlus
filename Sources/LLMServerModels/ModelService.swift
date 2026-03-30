import Foundation

public protocol ModelService: Sendable {
    func listModels() async -> [ModelInfo]
    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse
    func completeChat(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws -> OpenAIModels.ChatCompletionResponse
    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    func streamChat(request: OpenAIModels.ChatCompletionRequest, priority: RequestPriority) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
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

    public func queueDepth() async -> Int { 0 }
    public func activeSlotCount() async -> Int { 0 }
}
