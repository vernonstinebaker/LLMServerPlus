import Foundation
import LLMServerModels

public actor GenerationSessionManager: GenerationSessionManaging {
    struct PendingRequest {
        let requestId: String
        let request: GenerationRequest
        let enqueuedAt: Date
        let continuation: AsyncThrowingStream<ModelRuntimeEvent, Error>.Continuation
    }

    let generationBackend: any GenerationBackend
    let maxConcurrentSlots: Int
    let maxQueueDepth: Int
    let maxQueueWaitMs: Double?
    var activeTasks: [String: Task<Void, Never>] = [:]
    var ephemeralSessionIds: [String: String] = [:]
    var pendingRequests: [PendingRequest] = []

    public init(
        generationBackend: some GenerationBackend,
        maxConcurrentSlots: Int = 1,
        maxQueueDepth: Int = 10,
        maxQueueWaitMs: Double? = nil
    ) {
        self.generationBackend = generationBackend
        self.maxConcurrentSlots = max(1, maxConcurrentSlots)
        self.maxQueueDepth = maxQueueDepth
        self.maxQueueWaitMs = maxQueueWaitMs
    }

    public func backendIdentifier() -> GenerationBackendIdentifier {
        generationBackend.identifier
    }

    public func unloadAllCachedModels() async -> [String] {
        await generationBackend.unloadAllModels(except: nil)
    }

    public func respondWithToolsAndUsage(_ request: GenerationRequest) async throws -> UsageResult {
        var accumulator = GenerationUsageAccumulator()
        let events = try await scheduleGeneration(request)
        for try await event in events {
            accumulator.consume(event)
        }
        return accumulator.finalize()
    }

    public func streamEventsWithTools(
        _ request: GenerationRequest
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        try await scheduleGeneration(request)
    }

    public func cancelAllGenerations() async {
        for pending in pendingRequests {
            pending.continuation.finish()
        }
        pendingRequests.removeAll()
        for task in activeTasks.values {
            task.cancel()
        }
        activeTasks.removeAll()
        ephemeralSessionIds.removeAll()
    }

    public func pendingQueueDepth() async -> Int {
        let localPending = pendingRequests.count
        let backendPending = await generationBackend.concurrencySnapshot()?.pendingCount ?? 0
        return localPending + backendPending
    }

    public func activeSlotCount() async -> Int {
        let localActive = activeTasks.count
        let backendActive = await generationBackend.concurrencySnapshot()?.activeCount ?? 0
        return max(localActive, backendActive)
    }

    public func queueStatusSnapshot() async -> QueueStatusSnapshot {
        let localPending = pendingRequests.count
        let localActive = activeTasks.count
        let backendSnapshot = await generationBackend.concurrencySnapshot()
        return QueueStatusSnapshot(
            queueDepth: localPending + (backendSnapshot?.pendingCount ?? 0),
            activeSlots: max(localActive, backendSnapshot?.activeCount ?? 0),
            queueCapacity: maxQueueDepth,
            slotCapacity: maxConcurrentSlots
        )
    }

    public func prefixCacheStats() async -> PrefixCacheStats {
        await generationBackend.prefixCacheStats()
    }

    public func residentModelsSnapshot() async -> [ResidentModelSnapshot] {
        await generationBackend.residentModelsSnapshot()
    }
}

private struct GenerationUsageAccumulator {
    var accumulated = ""
    var reasoningAccumulated = ""
    var promptTokens = 0
    var completionTokens = 0
    var cachedTokens = 0
    var loopDetected = false
    var logprobs: [TokenLogprobData] = []
    var toolInvocations: [ToolInvocation] = []
    var queueWaitMs: Double?
    var generationStats: GenerationRuntimeStats?
    var rejectedToolCalls = 0
    var finishReason = "stop"

    mutating func consume(_ event: ModelRuntimeEvent) {
        switch event {
        case let .scheduling(waitMs):
            queueWaitMs = waitMs
        case let .tokens(text):
            accumulated += text
        case let .reasoning(text):
            reasoningAccumulated += text
        case let .finish(reason):
            finishReason = reason
        case let .usage(prompt, completion, cached, loop):
            promptTokens = prompt
            completionTokens = completion
            cachedTokens = cached
            loopDetected = loop
        case let .toolInvocation(name, argsJSON):
            toolInvocations.append(ToolInvocation(toolName: name, jsonArguments: argsJSON))
        case .rejectedToolCall:
            rejectedToolCalls += 1
        case let .tokenLogprobs(data):
            logprobs.append(data)
        case let .generationStats(stats):
            generationStats = stats
        }
    }

    func finalize() -> UsageResult {
        UsageResult(
            text: accumulated,
            reasoningText: reasoningAccumulated,
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            cachedTokens: cachedTokens,
            loopDetected: loopDetected,
            logprobs: logprobs,
            queueWaitMs: queueWaitMs,
            generationStats: generationStats,
            rejectedToolCalls: rejectedToolCalls > 0 ? rejectedToolCalls : nil,
            finishReason: finishReason,
            toolInvocations: toolInvocations
        )
    }
}
