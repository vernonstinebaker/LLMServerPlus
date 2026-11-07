import Foundation
import LLMServerModels

public actor GenerationSessionManager {
    private let generationBackend: any GenerationBackend
    private let maxConcurrentSlots: Int
    private let maxQueueDepth: Int
    private let maxQueueWaitMs: Double?
    private var activeTasks: [String: Task<Void, Never>] = [:]
    private var ephemeralSessionIds: [String: String] = [:]
    private var pendingRequests: [PendingRequest] = []

    private struct PendingRequest {
        let requestId: String
        let modelPath: String
        let modelName: String
        let messages: [OpenAIModels.ChatMessage]
        let parameters: GenerationParameters
        let stopSequences: [String]
        let tools: [OpenAIModels.ToolDefinition]
        let toolChoice: ToolChoiceOption?
        let enqueuedAt: Date
        let continuation: AsyncThrowingStream<ModelRuntimeEvent, Error>.Continuation
    }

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

    public func respondWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition] = [],
        toolChoice: ToolChoiceOption? = nil
    ) async throws -> String {
        let result = try await respondWithToolsAndUsage(
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            generation: generation,
            stopSequences: stopSequences,
            tools: tools,
            toolChoice: toolChoice
        )
        return result.text
    }

    public func respondWithToolsAndUsage(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition] = [],
        toolChoice: ToolChoiceOption? = nil
    ) async throws -> UsageResult {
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
        let events = try await scheduleGeneration(
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            parameters: generation,
            stopSequences: stopSequences,
            tools: tools,
            toolChoice: toolChoice
        )

        for try await event in events {
            switch event {
            case let .scheduling(waitMs):
                queueWaitMs = waitMs
            case let .tokens(text):
                accumulated += text
            case let .reasoning(text):
                reasoningAccumulated += text
            case let .usage(p, c, cached, loop):
                promptTokens = p
                completionTokens = c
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
            rejectedToolCalls: rejectedToolCalls > 0 ? rejectedToolCalls : nil
        )
    }

    public func streamEventsWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition] = [],
        toolChoice: ToolChoiceOption? = nil
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        try await scheduleGeneration(
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            parameters: generation,
            stopSequences: stopSequences,
            tools: tools,
            toolChoice: toolChoice
        )
    }

    public func streamWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition] = [],
        toolChoice: ToolChoiceOption? = nil
    ) async throws -> AsyncThrowingStream<String, Error> {
        let events = try await streamEventsWithTools(
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            generation: generation,
            stopSequences: stopSequences,
            tools: tools,
            toolChoice: toolChoice
        )

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var toolInvocations: [ServiceToolInvocation] = []
                    for try await event in events {
                        switch event {
                        case let .tokens(text):
                            if !text.isEmpty {
                                continuation.yield(text)
                            }
                        case let .toolInvocation(name, argsJSON):
                            let invocation = ServiceToolInvocation(toolName: name, jsonArguments: argsJSON)
                            toolInvocations.append(invocation)
                        case .rejectedToolCall:
                            break
                        case .scheduling, .reasoning, .usage, .tokenLogprobs, .generationStats:
                            break
                        }
                    }
                    if let firstInvocation = toolInvocations.first {
                        for invocation in toolInvocations {
                            continuation.yield(StreamingToolHint.encode(invocation.toolName))
                            continuation.yield(StreamingToolHint.encodeArgs(invocation.jsonArguments))
                        }
                        continuation.finish(throwing: ServiceToolInvocation(
                            toolName: firstInvocation.toolName,
                            jsonArguments: firstInvocation.jsonArguments,
                            toolCallId: firstInvocation.toolCallId,
                            toolInvocations: toolInvocations
                        ))
                        return
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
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

    // periphery:ignore
    public func activeSlotCount() -> Int {
        activeTasks.count
    }

    // periphery:ignore
    public func pendingQueueDepth() -> Int {
        pendingRequests.count
    }

    private func scheduleGeneration(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        if Task.isCancelled {
            throw CancellationError()
        }

        let requestId = UUID().uuidString
        let effectiveParameters = resolveParameters(parameters, requestId: requestId)

        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()

        continuation.onTermination = { @Sendable _ in
            Task {
                await self.cancelRequest(requestId: requestId)
            }
        }

        if activeTasks.count < maxConcurrentSlots {
            startGeneration(
                requestId: requestId,
                modelPath: modelPath,
                modelName: modelName,
                messages: messages,
                parameters: effectiveParameters,
                stopSequences: stopSequences,
                tools: tools,
                toolChoice: toolChoice,
                queueWaitMs: 0,
                continuation: continuation
            )
        } else {
            guard pendingRequests.count < maxQueueDepth else {
                ephemeralSessionIds.removeValue(forKey: requestId)
                continuation.finish(throwing: SchedulerError.queueFull)
                throw SchedulerError.queueFull
            }

            enqueuePendingRequest(PendingRequest(
                requestId: requestId,
                modelPath: modelPath,
                modelName: modelName,
                messages: messages,
                parameters: effectiveParameters,
                stopSequences: stopSequences,
                tools: tools,
                toolChoice: toolChoice,
                enqueuedAt: Date(),
                continuation: continuation
            ))
        }

        return stream
    }

    private func cleanupGeneration(requestId: String) async {
        activeTasks.removeValue(forKey: requestId)
        ephemeralSessionIds.removeValue(forKey: requestId)
        startPendingRequestsIfCapacityAllows()
    }

    private func startGeneration(
        requestId: String,
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?,
        queueWaitMs: Double,
        continuation: AsyncThrowingStream<ModelRuntimeEvent, Error>.Continuation
    ) {
        let backend = generationBackend
        let task = Task {
            await withTaskCancellationHandler {
                if case .terminated = continuation.yield(.scheduling(queueWaitMs: queueWaitMs)) {
                    return
                }
                let iterator = backend.generate(
                    requestId: requestId,
                    modelPath: modelPath,
                    modelName: modelName,
                    messages: messages,
                    parameters: parameters,
                    stopSequences: stopSequences,
                    tools: tools,
                    toolChoice: toolChoice
                )
                do {
                    for try await event in iterator {
                        try Task.checkCancellation()
                        if case .terminated = continuation.yield(event) {
                            throw CancellationError()
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            } onCancel: {
                continuation.finish()
            }
            await self.cleanupGeneration(requestId: requestId)
        }

        activeTasks[requestId] = task
    }

    private func cancelRequest(requestId: String) async {
        if let index = pendingRequests.firstIndex(where: { $0.requestId == requestId }) {
            let pending = pendingRequests.remove(at: index)
            pending.continuation.finish()
            ephemeralSessionIds.removeValue(forKey: requestId)
            return
        }

        activeTasks[requestId]?.cancel()
    }

    private func startPendingRequestsIfCapacityAllows() {
        while activeTasks.count < maxConcurrentSlots, !pendingRequests.isEmpty {
            let pending = pendingRequests.removeFirst()
            let queueWaitMs = Date().timeIntervalSince(pending.enqueuedAt) * 1000
            if let limit = maxQueueWaitMs, queueWaitMs > limit {
                pending.continuation.finish(throwing: SchedulerError.queueWaitExceeded(
                    waitMs: queueWaitMs, limitMs: limit
                ))
                continue
            }
            startGeneration(
                requestId: pending.requestId,
                modelPath: pending.modelPath,
                modelName: pending.modelName,
                messages: pending.messages,
                parameters: pending.parameters,
                stopSequences: pending.stopSequences,
                tools: pending.tools,
                toolChoice: pending.toolChoice,
                queueWaitMs: queueWaitMs,
                continuation: pending.continuation
            )
        }
    }

    private func enqueuePendingRequest(_ pending: PendingRequest) {
        let priority = pending.parameters.priority
        if let insertionIndex = pendingRequests.firstIndex(where: { $0.parameters.priority < priority }) {
            pendingRequests.insert(pending, at: insertionIndex)
        } else {
            pendingRequests.append(pending)
        }
    }

    private func resolveParameters(
        _ parameters: GenerationParameters,
        requestId: String
    ) -> GenerationParameters {
        guard parameters.sessionId == nil else { return parameters }
        let ephemeralId = UUID().uuidString
        ephemeralSessionIds[requestId] = ephemeralId
        return GenerationParameters(
            temperature: parameters.temperature,
            maxTokens: parameters.maxTokens,
            topPOverride: parameters.topPOverride,
            topKOverride: parameters.topKOverride,
            minPOverride: parameters.minPOverride,
            repetitionPenalty: parameters.repetitionPenalty,
            presencePenalty: parameters.presencePenalty,
            frequencyPenalty: parameters.frequencyPenalty,
            sessionId: ephemeralId,
            cacheHint: parameters.cacheHint,
            clientSessionId: parameters.clientSessionId,
            user: parameters.user,
            priority: parameters.priority,
            draftModelId: parameters.draftModelId,
            draftModelPath: parameters.draftModelPath,
            numDraftTokens: parameters.numDraftTokens,
            topLogprobs: parameters.topLogprobs,
            enableThinking: parameters.enableThinking,
            thinkingBudgetTokens: parameters.thinkingBudgetTokens,
            draftStrategy: parameters.draftStrategy,
            draftStrategyFromProfile: parameters.draftStrategyFromProfile
        )
    }
}

extension GenerationSessionManager: GenerationSessionManaging {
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

    public func queueCapacity() async -> Int {
        maxQueueDepth
    }

    public func slotCapacity() async -> Int {
        maxConcurrentSlots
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
