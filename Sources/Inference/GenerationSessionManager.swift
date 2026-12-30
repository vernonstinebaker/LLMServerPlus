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

    public func respondWithTools(_ request: GenerationRequest) async throws -> String {
        try await respondWithToolsAndUsage(request).text
    }

    public func respondWithToolsAndUsage(_ request: GenerationRequest) async throws -> UsageResult {
        var accumulator = GenerationUsageAccumulator()
        let events = try await scheduleGeneration(request)
        for try await event in events {
            accumulator.consume(event)
        }
        return try accumulator.finalize()
    }

    public func streamEventsWithTools(
        _ request: GenerationRequest
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        try await scheduleGeneration(request)
    }

    public func streamWithTools(_ request: GenerationRequest) async throws -> AsyncThrowingStream<String, Error> {
        let events = try await streamEventsWithTools(request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var toolInvocations: [ServiceToolInvocation] = []
                    for try await event in events {
                        Self.handleTextStreamEvent(event, toolInvocations: &toolInvocations, continuation: continuation)
                    }
                    if let first = toolInvocations.first {
                        for invocation in toolInvocations {
                            continuation.yield(StreamingToolHint.encode(invocation.toolName))
                            continuation.yield(StreamingToolHint.encodeArgs(invocation.jsonArguments))
                        }
                        continuation.finish(throwing: ServiceToolInvocation(
                            toolName: first.toolName,
                            jsonArguments: first.jsonArguments,
                            toolCallId: first.toolCallId,
                            toolInvocations: toolInvocations
                        ))
                        return
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private static func handleTextStreamEvent(
        _ event: ModelRuntimeEvent,
        toolInvocations: inout [ServiceToolInvocation],
        continuation: AsyncThrowingStream<String, Error>.Continuation
    ) {
        switch event {
        case let .tokens(text) where !text.isEmpty:
            continuation.yield(text)
        case let .toolInvocation(name, argsJSON):
            toolInvocations.append(ServiceToolInvocation(toolName: name, jsonArguments: argsJSON))
        case .tokens, .rejectedToolCall, .scheduling, .reasoning, .finish, .usage, .tokenLogprobs, .generationStats:
            break
        }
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
}

private struct GenerationUsageAccumulator {
    var accumulated = ""
    var reasoningAccumulated = ""
    var promptTokens = 0
    var completionTokens = 0
    var cachedTokens = 0
    var loopDetected = false
    var logprobs: [TokenLogprobData] = []
    var toolInvocations: [ServiceToolInvocation] = []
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
            toolInvocations.append(ServiceToolInvocation(toolName: name, jsonArguments: argsJSON))
        case .rejectedToolCall:
            rejectedToolCalls += 1
        case let .tokenLogprobs(data):
            logprobs.append(data)
        case let .generationStats(stats):
            generationStats = stats
        }
    }

    func finalize() throws -> UsageResult {
        if let firstInvocation = toolInvocations.first {
            throw ServiceToolInvocation(
                toolName: firstInvocation.toolName,
                jsonArguments: firstInvocation.jsonArguments,
                toolCallId: firstInvocation.toolCallId,
                toolInvocations: toolInvocations,
                promptTokens: promptTokens,
                completionTokens: completionTokens,
                cachedTokens: cachedTokens,
                queueWaitMs: queueWaitMs
            )
        }
        return UsageResult(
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
            finishReason: finishReason
        )
    }
}
