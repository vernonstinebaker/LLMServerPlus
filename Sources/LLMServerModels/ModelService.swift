import Foundation

public struct QueueStatusSnapshot: Sendable, Codable, Equatable {
    public let queueDepth: Int
    public let activeSlots: Int
    public let queueCapacity: Int
    public let slotCapacity: Int

    public init(queueDepth: Int, activeSlots: Int, queueCapacity: Int, slotCapacity: Int) {
        self.queueDepth = queueDepth
        self.activeSlots = activeSlots
        self.queueCapacity = queueCapacity
        self.slotCapacity = slotCapacity
    }
}

public protocol ModelService: Sendable {
    func listModels() async -> [ModelInfo]
    func createEmbeddings(request: OpenAIModels.EmbeddingRequest, priority: RequestPriority) async throws
        -> OpenAIModels.EmbeddingResponse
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
    func queueStatusSnapshot() async -> QueueStatusSnapshot
    func prefixCacheStats() async -> PrefixCacheStats
    func localRuntimeDiagnostics() async -> LocalRuntimeDiagnostics
    func localMemoryDiagnostics() async -> MemoryDiagnostics
    func latestBenchmarkDiagnostics() async -> BenchmarkDiagnostics
    func distributedInferenceDiagnostics() async -> DistributedInferenceDiagnostics
    func residentModelsSnapshot() async -> [ResidentModelSnapshot]
    func localMetricsSnapshot() async -> LocalMetricsSnapshot
    func unloadCachedModels() async throws -> [String]
}

public extension ModelService {
    func createEmbeddings(request: OpenAIModels.EmbeddingRequest, priority: RequestPriority) async throws
        -> OpenAIModels.EmbeddingResponse
    {
        throw NSError(domain: "LLMServerPlus", code: 501)
    }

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
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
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
        await queueStatusSnapshot().queueDepth
    }

    func activeSlotCount() async -> Int {
        await queueStatusSnapshot().activeSlots
    }

    func queueCapacity() async -> Int {
        await queueStatusSnapshot().queueCapacity
    }

    func slotCapacity() async -> Int {
        await queueStatusSnapshot().slotCapacity
    }

    func queueStatusSnapshot() async -> QueueStatusSnapshot {
        QueueStatusSnapshot(queueDepth: 0, activeSlots: 0, queueCapacity: 0, slotCapacity: 0)
    }

    func prefixCacheStats() async -> PrefixCacheStats {
        PrefixCacheStats()
    }

    func localRuntimeDiagnostics() async -> LocalRuntimeDiagnostics {
        LocalRuntimeDiagnostics(
            backendIdentifier: "mlx",
            streamMode: .scopedNewStream,
            appliedWiredLimitMB: nil
        )
    }

    func localMemoryDiagnostics() async -> MemoryDiagnostics {
        MemoryDiagnostics(
            physicalMemoryBytes: Int64(ProcessInfo.processInfo.physicalMemory),
            mlxMemoryCacheLimitBytes: nil,
            appliedWiredLimitMB: nil
        )
    }

    func latestBenchmarkDiagnostics() async -> BenchmarkDiagnostics {
        .noResult
    }

    func distributedInferenceDiagnostics() async -> DistributedInferenceDiagnostics {
        .evaluationOnly(
            jacclAvailable: false,
            anyDistributedBackendAvailable: false,
            recommendedAction: "Distributed inference is disabled."
        )
    }

    func residentModelsSnapshot() async -> [ResidentModelSnapshot] {
        []
    }

    func localMetricsSnapshot() async -> LocalMetricsSnapshot {
        async let queue = queueStatusSnapshot()
        async let cache = prefixCacheStats()
        async let resident = residentModelsSnapshot()
        return await LocalMetricsSnapshot(
            processStartTimeSeconds: Date().timeIntervalSince1970,
            queueStatus: queue,
            prefixCache: cache,
            residentModels: resident
        )
    }

    func unloadCachedModels() async throws -> [String] {
        throw NSError(domain: "LLMServerPlus", code: 501)
    }
}
