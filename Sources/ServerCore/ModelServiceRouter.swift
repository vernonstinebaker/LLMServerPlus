import Foundation
import LLMServerModels
import Providers

public struct ModelServiceRouter: ModelService {
    private let localService: any ModelService
    private let providers: [String: any ProviderService]

    public init(localService: any ModelService, providers: [String: any ProviderService]) {
        self.localService = localService
        self.providers = providers
    }

    public func listModels() async -> [ModelInfo] {
        var allModels = await localService.listModels()

        for provider in providers.values {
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
        for (name, provider) in providers.sorted(by: { $0.key.count > $1.key.count }) {
            if modelId.hasPrefix("\(name)/") {
                print("DEBUG resolveService: model '\(modelId)' matched provider '\(name)'")
                return ProviderAdapter(provider: provider)
            }
        }
        print("DEBUG resolveService: model '\(modelId)' -> LOCAL (providers: \(providers.keys.sorted()))")
        return localService
    }
}

private struct ProviderAdapter: ModelService {
    let provider: any ProviderService

    func listModels() async -> [ModelInfo] {
        (try? await provider.listModels()) ?? []
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        try await provider.completeChat(request: upstreamRequest(from: request))
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await provider.streamChat(request: upstreamRequest(from: request))
    }

    private func upstreamRequest(from request: OpenAIModels.ChatCompletionRequest) -> OpenAIModels.ChatCompletionRequest {
        guard let slashIdx = request.model.firstIndex(of: "/") else {
            return request
        }

        return OpenAIModels.ChatCompletionRequest(
            model: String(request.model[request.model.index(after: slashIdx)...]),
            messages: request.messages,
            maxTokens: request.maxTokens,
            temperature: request.temperature,
            topP: request.topP,
            stream: request.stream,
            stop: request.stop,
            tools: request.tools,
            toolChoice: request.toolChoice,
            responseFormat: request.responseFormat
        )
    }
}
