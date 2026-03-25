import Foundation
import LLMServerModels
import Inference
import Providers

public final class ModelServiceRouter: ModelService, @unchecked Sendable {
    private let localService: any ModelService
    private let providers: [String: any ProviderService]

    public init(localService: any ModelService, providers: [String: any ProviderService]) {
        self.localService = localService
        self.providers = providers
    }

    public func listModels() async -> [ModelInfo] {
        var allModels = await localService.listModels()

        for (name, provider) in providers {
            if let remoteModels = try? await provider.listModels() {
                allModels.append(contentsOf: remoteModels)
            }
        }

        return allModels.sorted { $0.id < $1.id }
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        let service = resolveService(for: request.model)
        return try await service.completeChat(request: request)
    }

    public func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let service = resolveService(for: request.model)
        return try await service.streamChat(request: request)
    }

    private func resolveService(for modelId: String) -> any ModelService {
        // Check if model ID has a provider prefix (e.g., "openai/gpt-4o")
        for (name, provider) in providers {
            if modelId.hasPrefix("\(name)/") {
                return ProviderAdapter(provider: provider)
            }
        }
        return localService
    }
}

private struct ProviderAdapter: ModelService, @unchecked Sendable {
    let provider: any ProviderService

    func listModels() async -> [ModelInfo] {
        (try? await provider.listModels()) ?? []
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        // Strip provider prefix from model name for the upstream request
        var proxyRequest = request
        if let slashIdx = request.model.firstIndex(of: "/") {
            let upstreamModel = String(request.model[request.model.index(after: slashIdx)...])
            proxyRequest = OpenAIModels.ChatCompletionRequest(
                model: upstreamModel,
                messages: request.messages,
                maxTokens: request.maxTokens,
                temperature: request.temperature,
                topP: request.topP,
                stream: request.stream,
                stop: request.stop
            )
        }
        return try await provider.completeChat(request: proxyRequest)
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        var proxyRequest = request
        if let slashIdx = request.model.firstIndex(of: "/") {
            let upstreamModel = String(request.model[request.model.index(after: slashIdx)...])
            proxyRequest = OpenAIModels.ChatCompletionRequest(
                model: upstreamModel,
                messages: request.messages,
                maxTokens: request.maxTokens,
                temperature: request.temperature,
                topP: request.topP,
                stream: request.stream,
                stop: request.stop
            )
        }
        return try await provider.streamChat(request: proxyRequest)
    }
}
