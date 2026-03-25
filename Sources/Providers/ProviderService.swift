import Foundation
import LLMServerModels

public protocol ProviderService: Sendable {
    var providerName: String { get }
    func listModels() async throws -> [ModelInfo]
    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse
    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
}
