import Foundation
import LLMServerModels

public actor ModelRuntime {
    private let generationBackend: any GenerationBackend
    private let maxConcurrentSlots: Int
    private let maxQueueDepth: Int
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
        let continuation: AsyncThrowingStream<ModelRuntimeEvent, Error>.Continuation
    }

    public init(
        generationBackend: some GenerationBackend,
        maxConcurrentSlots: Int = 1,
        maxQueueDepth: Int = 10
    ) {
        self.generationBackend = generationBackend
        self.maxConcurrentSlots = max(1, maxConcurrentSlots)
        self.maxQueueDepth = maxQueueDepth
    }

    public func unloadModel(name: String) async {
        await generationBackend.unloadModel(name: name)
    }

    public func unloadAllModels(except name: String? = nil) async {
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

    public func activeSlotCount() -> Int {
        activeTasks.count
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

        let requestId = UUID().uuidString
        let effectiveParameters = resolveParameters(parameters, requestId: requestId)

        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()

        continuation.onTermination = { @Sendable _ in
            Task {
                await self.cancelRequest(requestId: requestId)
            }
        }

        if await generationBackend.usesBackendScheduling() {
            let ingressLimit = maxConcurrentSlots + maxQueueDepth
            guard activeTasks.count < ingressLimit else {
                ephemeralSessionIds.removeValue(forKey: requestId)
                continuation.finish(throwing: SchedulerError.queueFull)
                throw SchedulerError.queueFull
            }

            startGeneration(
                requestId: requestId,
                modelPath: modelPath,
                modelName: modelName,
                messages: messages,
                parameters: effectiveParameters,
                stopSequences: stopSequences,
                tools: tools,
                toolChoice: toolChoice,
                continuation: continuation
            )
        } else if activeTasks.count < maxConcurrentSlots {
            startGeneration(
                requestId: requestId,
                modelPath: modelPath,
                modelName: modelName,
                messages: messages,
                parameters: effectiveParameters,
                stopSequences: stopSequences,
                tools: tools,
                toolChoice: toolChoice,
                continuation: continuation
            )
        } else {
            guard pendingRequests.count < maxQueueDepth else {
                ephemeralSessionIds.removeValue(forKey: requestId)
                continuation.finish(throwing: SchedulerError.queueFull)
                throw SchedulerError.queueFull
            }

            let pending = PendingRequest(
                requestId: requestId,
                modelPath: modelPath,
                modelName: modelName,
                messages: messages,
                parameters: effectiveParameters,
                stopSequences: stopSequences,
                tools: tools,
                toolChoice: toolChoice,
                continuation: continuation
            )
            enqueuePendingRequest(pending)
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
        continuation: AsyncThrowingStream<ModelRuntimeEvent, Error>.Continuation
    ) {
        let backend = generationBackend
        let task = Task {
            await withTaskCancellationHandler {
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

    private func startPendingRequestsIfCapacityAllows() {
        while activeTasks.count < maxConcurrentSlots, !pendingRequests.isEmpty {
            let pending = pendingRequests.removeFirst()
            startGeneration(
                requestId: pending.requestId,
                modelPath: pending.modelPath,
                modelName: pending.modelName,
                messages: pending.messages,
                parameters: pending.parameters,
                stopSequences: pending.stopSequences,
                tools: pending.tools,
                toolChoice: pending.toolChoice,
                continuation: pending.continuation
            )
        }
    }

    private func enqueuePendingRequest(_ pending: PendingRequest) {
        if let insertionIndex = pendingRequests.firstIndex(where: {
            $0.parameters.priority < pending.parameters.priority
        }) {
            pendingRequests.insert(pending, at: insertionIndex)
        } else {
            pendingRequests.append(pending)
        }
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
            priority: parameters.priority,
            draftModelId: parameters.draftModelId,
            draftModelPath: parameters.draftModelPath,
            numDraftTokens: parameters.numDraftTokens,
            topLogprobs: parameters.topLogprobs,
            enableThinking: parameters.enableThinking,
            draftStrategy: parameters.draftStrategy
        )
    }
}

extension ModelRuntime: ModelRuntimeServing {
    public func pendingQueueDepth() async -> Int {
        if await generationBackend.usesBackendScheduling() {
            return await generationBackend.concurrencySnapshot()?.pendingCount ?? 0
        }
        return pendingRequests.count
    }

    public func activeSlotCount() async -> Int {
        await generationBackend.concurrencySnapshot()?.activeCount ?? activeTasks.count
    }

    public func queueCapacity() async -> Int {
        maxQueueDepth
    }

    public func slotCapacity() async -> Int {
        maxConcurrentSlots
    }

    public func queueStatusSnapshot() async -> QueueStatusSnapshot {
        let backendSnapshot = await generationBackend.concurrencySnapshot()
        let queueDepth: Int
        if await generationBackend.usesBackendScheduling() {
            queueDepth = backendSnapshot?.pendingCount ?? 0
        } else {
            queueDepth = pendingRequests.count
        }
        return QueueStatusSnapshot(
            queueDepth: queueDepth,
            activeSlots: backendSnapshot?.activeCount ?? activeTasks.count,
            queueCapacity: maxQueueDepth,
            slotCapacity: maxConcurrentSlots
        )
    }

    public func prefixCacheStats() async -> PrefixCacheStats {
        await generationBackend.prefixCacheStats()
    }
}
