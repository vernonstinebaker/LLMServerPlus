import Foundation
import LLMServerModels

// ModelRuntime owns request scheduling, concurrency limits, and queue management.
// It assigns ephemeral session IDs to stateless requests and tears them down when
// slots complete. It does not load or cache model weights; all model-lifecycle
// work is delegated to the injected GenerationBackend.

public actor ModelRuntime {
    private struct PendingRequest {
        let id: String
        let modelPath: String
        let modelName: String
        let messages: [OpenAIModels.ChatMessage]
        let parameters: GenerationParameters
        let stopSequences: [String]
        let tools: [OpenAIModels.ToolDefinition]
        let toolChoice: ToolChoiceOption?
        let continuation: CheckedContinuation<AsyncThrowingStream<ModelRuntimeEvent, Error>, Error>
        var priority: RequestPriority {
            parameters.priority
        }
    }

    private let generationBackend: any GenerationBackend
    private let maxConcurrentSlots: Int
    private let maxQueueDepth: Int
    private var activeSlots: [String: GenerationSlot] = [:]
    private var pendingRequests: [PendingRequest] = []
    private var ephemeralSessionIds: [String: String] = [:]

    public init(
        generationBackend: some GenerationBackend,
        maxConcurrentSlots: Int = 1,
        maxQueueDepth: Int = 10
    ) {
        self.generationBackend = generationBackend
        self.maxConcurrentSlots = maxConcurrentSlots
        self.maxQueueDepth = maxQueueDepth
    }

    public func unloadModel(name: String) async {
        await cancelAllGenerations()
        await generationBackend.unloadModel(name: name)
    }

    public func unloadAllModels(except name: String? = nil) async {
        await cancelAllGenerations()
        await generationBackend.unloadAllModels(except: name)
    }

    public func loadModel(at path: String, name: String) async throws {
        try await generationBackend.preloadModel(at: path, name: name)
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
            case let .tokenLogprobs(data):
                logprobs.append(data)
            }
        }

        if let firstInvocation = toolInvocations.first {
            throw ServiceToolInvocation(
                toolName: firstInvocation.toolName,
                jsonArguments: firstInvocation.jsonArguments,
                toolCallId: firstInvocation.toolCallId,
                toolInvocations: toolInvocations
            )
        }

        return UsageResult(
            text: accumulated,
            reasoningText: reasoningAccumulated,
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            cachedTokens: cachedTokens,
            loopDetected: loopDetected,
            logprobs: logprobs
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
                        case .reasoning:
                            break
                        case .usage:
                            break
                        case let .toolInvocation(name, argsJSON):
                            let invocation = ServiceToolInvocation(toolName: name, jsonArguments: argsJSON)
                            toolInvocations.append(invocation)
                        case .tokenLogprobs:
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
        for slot in activeSlots.values {
            slot.task.cancel()
        }
        activeSlots.removeAll()

        for (_, ephemeralId) in ephemeralSessionIds {
            await generationBackend.invalidateSession(id: ephemeralId)
        }
        ephemeralSessionIds.removeAll()

        for pending in pendingRequests {
            pending.continuation.resume(throwing: CancellationError())
        }
        pendingRequests.removeAll()
    }

    public func activeSlotCount() -> Int {
        activeSlots.count
    }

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
        if Task.isCancelled { throw CancellationError() }

        if activeSlots.count < maxConcurrentSlots {
            return try await withCheckedThrowingContinuation { continuation in
                let requestId = UUID().uuidString
                let pending = PendingRequest(
                    id: requestId,
                    modelPath: modelPath,
                    modelName: modelName,
                    messages: messages,
                    parameters: parameters,
                    stopSequences: stopSequences,
                    tools: tools,
                    toolChoice: toolChoice,
                    continuation: continuation
                )
                dispatchSlot(pending: pending)
            }
        }

        guard pendingRequests.count < maxQueueDepth else {
            throw SchedulerError.queueFull
        }

        let requestId = UUID().uuidString
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let newRequest = PendingRequest(
                    id: requestId,
                    modelPath: modelPath,
                    modelName: modelName,
                    messages: messages,
                    parameters: parameters,
                    stopSequences: stopSequences,
                    tools: tools,
                    toolChoice: toolChoice,
                    continuation: continuation
                )
                let insertIndex = pendingRequests.lastIndex(where: { $0.priority >= newRequest.priority })
                    .map { $0 + 1 } ?? 0
                pendingRequests.insert(newRequest, at: insertIndex)
            }
        } onCancel: { [weak self] in
            Task { [weak self] in await self?.cancelPendingRequest(id: requestId) }
        }
    }

    private func cancelPendingRequest(id: String) {
        guard let index = pendingRequests.firstIndex(where: { $0.id == id }) else { return }
        let pending = pendingRequests.remove(at: index)
        pending.continuation.resume(throwing: CancellationError())
    }

    private func slotDidFinish(id: String) {
        activeSlots.removeValue(forKey: id)
        if let ephemeralId = ephemeralSessionIds.removeValue(forKey: id) {
            Task { await generationBackend.invalidateSession(id: ephemeralId) }
        }
        promoteNextPending()
    }

    private func promoteNextPending() {
        guard !pendingRequests.isEmpty, activeSlots.count < maxConcurrentSlots else { return }
        let pending = pendingRequests.removeFirst()
        dispatchSlot(pending: pending)
    }

    private func dispatchSlot(pending: PendingRequest) {
        let requestId = pending.id
        let (forwardedStream, forwardContinuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()

        let effectiveParameters: GenerationParameters
        if pending.parameters.sessionId == nil {
            let ephemeralId = UUID().uuidString
            ephemeralSessionIds[requestId] = ephemeralId
            effectiveParameters = GenerationParameters(
                temperature: pending.parameters.temperature,
                maxTokens: pending.parameters.maxTokens,
                topPOverride: pending.parameters.topPOverride,
                topKOverride: pending.parameters.topKOverride,
                minPOverride: pending.parameters.minPOverride,
                repetitionPenalty: pending.parameters.repetitionPenalty,
                presencePenalty: pending.parameters.presencePenalty,
                frequencyPenalty: pending.parameters.frequencyPenalty,
                sessionId: ephemeralId,
                cacheHint: pending.parameters.cacheHint,
                priority: pending.parameters.priority,
                draftModelId: pending.parameters.draftModelId,
                draftModelPath: pending.parameters.draftModelPath,
                numDraftTokens: pending.parameters.numDraftTokens,
                topLogprobs: pending.parameters.topLogprobs,
                enableThinking: pending.parameters.enableThinking
            )
        } else {
            effectiveParameters = pending.parameters
        }

        let slotTask = Task {
            do {
                let source = generationBackend.generate(
                    requestId: requestId,
                    modelPath: pending.modelPath,
                    modelName: pending.modelName,
                    messages: pending.messages,
                    parameters: effectiveParameters,
                    stopSequences: pending.stopSequences,
                    tools: pending.tools,
                    toolChoice: pending.toolChoice
                )
                for try await event in source {
                    try Task.checkCancellation()
                    forwardContinuation.yield(event)
                }
                forwardContinuation.finish()
            } catch is CancellationError {
                forwardContinuation.finish()
            } catch {
                forwardContinuation.finish(throwing: error)
            }
            let actor = self
            await actor.slotDidFinish(id: requestId)
        }

        forwardContinuation.onTermination = { @Sendable _ in slotTask.cancel() }
        activeSlots[requestId] = GenerationSlot(task: slotTask)
        pending.continuation.resume(returning: forwardedStream)
    }
}

extension ModelRuntime: ModelRuntimeServing {
    public func pendingQueueDepth() async -> Int {
        pendingRequests.count
    }

    public func activeSlotCount() async -> Int {
        activeSlots.count
    }

    public func queueCapacity() async -> Int {
        maxQueueDepth
    }

    public func slotCapacity() async -> Int {
        maxConcurrentSlots
    }

    public func queueStatusSnapshot() async -> QueueStatusSnapshot {
        QueueStatusSnapshot(
            queueDepth: pendingRequests.count,
            activeSlots: activeSlots.count,
            queueCapacity: maxQueueDepth,
            slotCapacity: maxConcurrentSlots
        )
    }

    public func prefixCacheStats() async -> PrefixCacheStats {
        await generationBackend.prefixCacheStats()
    }
}
