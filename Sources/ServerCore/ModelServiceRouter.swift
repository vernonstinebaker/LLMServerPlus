import Foundation
import LLMServerModels
import Providers

public struct ModelServiceRouter: ModelService {
    private let localService: any ModelService
    private let providers: [String: any ProviderService]
    private let remoteModelCache = RemoteModelListCache()

    public init(localService: any ModelService, providers: [String: any ProviderService]) {
        self.localService = localService
        self.providers = providers
    }

    public func listModels() async -> [ModelInfo] {
        await withTaskGroup(of: [ModelInfo].self) { group in
            group.addTask { await localService.listModels() }
            for (name, provider) in providers {
                group.addTask { await remoteModelCache.models(providerName: name, provider: provider) }
            }
            var all: [ModelInfo] = []
            for await models in group {
                all.append(contentsOf: models)
            }
            return all.sorted { $0.id < $1.id }
        }
    }

    public func createEmbeddings(
        request: OpenAIModels.EmbeddingRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.EmbeddingResponse {
        let service = resolveService(for: request.model)
        return try await service.createEmbeddings(request: request, priority: priority)
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        let service = resolveService(for: request.model)
        return try await service.completeChat(request: request)
    }

    public func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        let service = resolveService(for: request.model)
        return try await service.completeChat(request: request, priority: priority)
    }

    public func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let service = resolveService(for: request.model)
        return try await service.streamChat(request: request)
    }

    public func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let service = resolveService(for: request.model)
        return try await service.streamChat(request: request, priority: priority)
    }

    public func streamNormalizedEvents(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        let service = resolveService(for: request.model)
        return try await service.streamNormalizedEvents(request: request)
    }

    public func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        let service = resolveService(for: request.model)
        return try await service.streamNormalizedEvents(request: request, priority: priority)
    }

    public func queueStatusSnapshot() async -> QueueStatusSnapshot {
        await localService.queueStatusSnapshot()
    }

    public func prefixCacheStats() async -> PrefixCacheStats {
        await localService.prefixCacheStats()
    }

    public func localRuntimeDiagnostics() async -> LocalRuntimeDiagnostics {
        await localService.localRuntimeDiagnostics()
    }

    public func localMemoryDiagnostics() async -> MemoryDiagnostics {
        await localService.localMemoryDiagnostics()
    }

    public func latestBenchmarkDiagnostics() async -> BenchmarkDiagnostics {
        await localService.latestBenchmarkDiagnostics()
    }

    public func distributedInferenceDiagnostics() async -> DistributedInferenceDiagnostics {
        await localService.distributedInferenceDiagnostics()
    }

    public func residentModelsSnapshot() async -> [ResidentModelSnapshot] {
        await localService.residentModelsSnapshot()
    }

    public func localMetricsSnapshot() async -> LocalMetricsSnapshot {
        await localService.localMetricsSnapshot()
    }

    public func unloadCachedModels() async throws -> [String] {
        try await localService.unloadCachedModels()
    }

    private func resolveService(for modelId: String) -> any ModelService {
        for (name, provider) in providers.sorted(by: { $0.key.count > $1.key.count })
            where modelId.hasPrefix("\(name)/")
        {
            return ProviderAdapter(provider: provider)
        }
        return localService
    }
}

public actor RemoteModelListCache {
    private struct CacheEntry {
        let models: [ModelInfo]
        let timestamp: Date
    }

    private let ttl: TimeInterval
    private var cache: [String: CacheEntry] = [:]
    private var inFlight: [String: Task<[ModelInfo], Error>] = [:]

    public init(ttl: TimeInterval = 300) {
        self.ttl = ttl
    }

    public func models(providerName: String, provider: any ProviderService) async -> [ModelInfo] {
        let now = Date()
        if let entry = cache[providerName], now.timeIntervalSince(entry.timestamp) < ttl {
            return entry.models
        }

        if let task = inFlight[providerName] {
            return await resolvedModels(from: task, providerName: providerName)
        }

        let task = Task { try await provider.listModels() }
        inFlight[providerName] = task
        let models = await resolvedModels(from: task, providerName: providerName)
        inFlight[providerName] = nil
        return models
    }

    public func modelCount(providerName: String, provider: any ProviderService) async -> Int {
        if let entry = cache[providerName] {
            return entry.models.count
        }
        return await (models(providerName: providerName, provider: provider)).count
    }

    public func aggregatedModelCount(providers: [String: any ProviderService]) async -> Int {
        await withTaskGroup(of: Int.self) { group in
            for (name, provider) in providers {
                group.addTask {
                    await self.modelCount(providerName: name, provider: provider)
                }
            }
            var total = 0
            for await count in group {
                total += count
            }
            return total
        }
    }

    private func resolvedModels(from task: Task<[ModelInfo], Error>, providerName: String) async -> [ModelInfo] {
        do {
            let models = try await task.value
            cache[providerName] = CacheEntry(models: models, timestamp: Date())
            return models
        } catch {
            return cache[providerName]?.models ?? []
        }
    }
}

private struct ProviderAdapter: ModelService {
    let provider: any ProviderService

    func listModels() async -> [ModelInfo] {
        await (try? provider.listModels()) ?? []
    }

    func createEmbeddings(
        request: OpenAIModels.EmbeddingRequest,
        priority _: RequestPriority
    ) async throws -> OpenAIModels.EmbeddingResponse {
        throw RemoteCapabilityError(
            provider: "remote-providers",
            capability: "embeddings",
            reason: "remote provider proxying serves chat models only"
        )
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        try await provider.completeChat(request: upstreamRequest(from: request))
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await provider.streamChat(request: upstreamRequest(from: request))
    }

    func streamNormalizedEvents(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        try await provider.streamNormalizedEvents(request: upstreamRequest(from: request))
    }

    /// Remote providers are always dispatched immediately; queue priority is
    /// a local-inference scheduling concept and is intentionally not forwarded.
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

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        try await streamNormalizedEvents(request: request)
    }

    private func upstreamRequest(from request: OpenAIModels.ChatCompletionRequest) -> OpenAIModels
        .ChatCompletionRequest
    {
        guard let slashIdx = request.model.firstIndex(of: "/") else {
            return request
        }
        return request.with(model: String(request.model[request.model.index(after: slashIdx)...]))
    }
}
