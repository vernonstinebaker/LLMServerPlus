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
    func queueDepth() async -> Int
    func activeSlotCount() async -> Int
    func queueCapacity() async -> Int
    func slotCapacity() async -> Int
    func queueStatusSnapshot() async -> QueueStatusSnapshot
    func prefixCacheStats() async -> PrefixCacheStats
    func localRuntimeDiagnostics() async -> LocalRuntimeDiagnostics
    func localMemoryDiagnostics() async -> MemoryDiagnostics
    func latestBenchmarkDiagnostics() async -> BenchmarkDiagnostics
    func distributedInferenceDiagnostics() async -> DistributedInferenceDiagnostics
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

    func queueStatusSnapshot() async -> QueueStatusSnapshot {
        await QueueStatusSnapshot(
            queueDepth: queueDepth(),
            activeSlots: activeSlotCount(),
            queueCapacity: queueCapacity(),
            slotCapacity: slotCapacity()
        )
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
        DistributedInferenceDiagnostics(
            configuredMode: .off,
            effectiveMode: "local-only",
            discoveryEnabled: false,
            staticPeerCount: 0,
            trustMode: .tofu,
            jacclAvailable: false,
            anyDistributedBackendAvailable: false,
            executionReady: false,
            recommendedAction: "Distributed inference is disabled.",
            notes: []
        )
    }

    func unloadCachedModels() async throws -> [String] {
        throw NSError(domain: "LLMServerPlus", code: 501)
    }
}
