import Foundation
import LLMServerModels
import MLX

extension MLXService {
    public func localRuntimeDiagnostics() async -> LocalRuntimeDiagnostics {
        let backendIdentifier = await runtime.backendIdentifier()
        let speculative = await speculativeDiagnostics.current()
        let lastGenerationStats = await speculativeDiagnostics.lastGenerationStatsSnapshot()
        let activeModelID = await activeModelDiagnostics.current()
        let queueStatus = await runtime.queueStatusSnapshot()
        let cacheStats = await runtime.prefixCacheStats()
        let rollingLatency = await latencyTracker.diagnostics()
        return LocalRuntimeDiagnostics(
            backendIdentifier: backendIdentifier.rawValue,
            streamMode: streamMode,
            appliedWiredLimitMB: appliedWiredLimitMB,
            speculativeProfile: speculative.profile,
            speculativeActive: speculative.isActive,
            activeDraftStrategy: speculative.strategy?.kindName,
            activeDrafterPath: speculative.drafterPath,
            speculativeFallbackReason: speculative.fallbackReason,
            activeModelID: activeModelID,
            runtimeProfile: runtimeProfile,
            queueStatus: queueStatus,
            cacheStats: cacheStats,
            mlxMemoryCacheLimitBytes: Memory.cacheLimit,
            rollingLatency: rollingLatency,
            lastGenerationStats: lastGenerationStats,
            speculativeBlockSize: speculativeBlockSize
        )
    }

    public func localMemoryDiagnostics() async -> MemoryDiagnostics {
        MemoryDiagnostics(
            physicalMemoryBytes: Int64(ProcessInfo.processInfo.physicalMemory),
            mlxMemoryCacheLimitBytes: Memory.cacheLimit,
            appliedWiredLimitMB: appliedWiredLimitMB
        )
    }

    public func distributedInferenceDiagnostics() async -> DistributedInferenceDiagnostics {
        let anyBackend = DistributedRuntimeProbe.backendAvailable(named: nil)
        let jacclAvailable = DistributedRuntimeProbe.backendAvailable(named: "jaccl")
        let mode = distributedInference.mode
        return DistributedInferenceDiagnostics.evaluationOnly(
            config: distributedInference,
            jacclAvailable: jacclAvailable,
            anyDistributedBackendAvailable: anyBackend,
            recommendedAction: DistributedRuntimeProbe.recommendation(for: mode, anyBackendAvailable: anyBackend),
            notes: DistributedRuntimeProbe.notes(
                mode: mode,
                jacclAvailable: jacclAvailable,
                anyBackendAvailable: anyBackend
            )
        )
    }

    func prepareGenerationRequest(
        for request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> GenerationRequest {
        guard let modelPath = resolveModelPath(request.model) else {
            throw MLXServiceError.modelNotFound(request.model)
        }
        try validateModelConfig(at: modelPath)
        await activeModelDiagnostics.update(modelID: request.model)
        let (generation, resolution) = generationParameters(for: request, priority: priority)
        await speculativeDiagnostics.update(resolution)
        return GenerationRequest(
            modelPath: modelPath,
            modelName: request.model,
            messages: request.messages,
            generation: generation,
            stopSequences: request.stop ?? [],
            tools: request.tools ?? [],
            toolChoice: request.toolChoice?.runtimeChoice
        )
    }

    func resolveModelPath(_ modelID: String) -> String? {
        let parts = modelID.split(separator: "/").map(String.init)
        let url = parts.reduce(URL(fileURLWithPath: modelsDirectory)) { $0.appendingPathComponent($1) }
        let rootPath = URL(fileURLWithPath: modelsDirectory).standardized.path
        let candidatePath = url.standardized.path
        guard
            candidatePath.hasPrefix(rootPath + "/") || candidatePath == rootPath,
            discovery.isValidModel(at: url) else { return nil }
        return candidatePath
    }

    private func cachedModelsListing() -> [ModelInfo] {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: modelsDirectory))?[.modificationDate] as? Date
        if let listingCache, listingCache.path == modelsDirectory, listingCache.mtime == mtime {
            return listingCache.models
        }
        let models = discovery.scanModels(at: modelsDirectory, detail: .listing)
        listingCache = CachedModelListing(path: modelsDirectory, mtime: mtime, models: models)
        return models
    }

    private func validateModelConfig(at path: String) throws {
        let configURL = URL(fileURLWithPath: path).appendingPathComponent("config.json")
        guard
            let data = try? Data(contentsOf: configURL),
            let config = try? JSONDecoder.json5().decode(ModelQuantizationConfig.self, from: data),
            let bits = config.quantization?.bits else { return }
        guard [2, 3, 4, 5, 6, 8].contains(bits) else {
            throw MLXServiceError.unsupportedQuantization(bits)
        }
    }

    private func generationParameters(
        for request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) -> (GenerationParameters, SpeculativeDecodingResolution) {
        let resolution = speculativeResolver.resolve(
            request: request,
            modelsDirectory: modelsDirectory,
            profile: speculativeDecodingProfile,
            draftModelPaths: draftModelPaths,
            cachedListing: cachedModelsListing(),
            defaultBlockSize: speculativeBlockSize
        )
        let parameters = GenerationParameters(
            temperature: Float(request.temperature ?? 0.7),
            maxTokens: request.maxTokens ?? 2048,
            topPOverride: request.topP.map(Float.init),
            topKOverride: request.topK,
            minPOverride: request.minP.map(Float.init),
            repetitionPenalty: request.repetitionPenalty.map(Float.init),
            presencePenalty: request.presencePenalty.map(Float.init),
            frequencyPenalty: request.frequencyPenalty.map(Float.init),
            sessionId: request.sessionId,
            cacheHint: nil,
            clientSessionId: ConversationSessionKey.effective(
                sessionID: request.sessionId,
                forwardedSessionID: request.forwardedSessionID
            ),
            user: request.user,
            priority: priority,
            draftModelId: request.draftModel,
            draftModelPath: resolution.drafterPath,
            numDraftTokens: request.numDraftTokens ?? 2,
            topLogprobs: request.topLogprobs,
            thinking: request.includeReasoning.map(ThinkingPreference.init) ?? .disabled,
            thinkingBudgetTokens: request.thinkingBudget,
            draftStrategy: resolution.strategy,
            draftStrategyFromProfile: resolution.strategy != nil
                && request.draftStrategy == nil
                && request.draftModel == nil
        )
        return (parameters, resolution)
    }

    private struct ChatStreamContext {
        let id: String
        let created: Int64
        let model: String
        let streamStartedAt: Date
        var toolInvocations: [ServiceToolInvocation] = []
        var pendingLogprobs: [TokenLogprobData] = []
        var queueWaitMs: Double?
        var rejectedToolCalls = 0
        var recordedTTFT = false
    }

    func chatCompletionResponse(from result: UsageResult, model: String) -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-\(UUID().uuidString.prefix(8))",
            created: Int64(Date().timeIntervalSince1970),
            model: model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: OpenAIModels.ChatMessage(
                    role: "assistant",
                    content: .text(result.text),
                    reasoningContent: result.reasoningText.isEmpty ? nil : result.reasoningText
                ),
                finishReason: "stop",
                logprobs: result.logprobs.isEmpty ? nil : Self.makeChoiceLogprobs(from: result.logprobs)
            )],
            usage: OpenAIModels.Usage(
                promptTokens: result.promptTokens,
                completionTokens: result.completionTokens,
                totalTokens: result.promptTokens + result.completionTokens,
                xLoopDetected: result.loopDetected ? true : nil,
                xQueueWaitMs: result.queueWaitMs,
                promptTokensDetails: result.cachedTokens > 0 ? .init(cachedTokens: result.cachedTokens) : nil
            )
        )
    }

    func toolCallCompletionResponse(
        from invocation: ServiceToolInvocation,
        model: String
    ) -> OpenAIModels.ChatCompletionResponse {
        let promptTokens = invocation.promptTokens ?? 0
        let completionTokens = invocation.completionTokens ?? 0
        return OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-\(UUID().uuidString.prefix(8))",
            created: Int64(Date().timeIntervalSince1970),
            model: model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: OpenAIModels.ChatMessage(
                    role: "assistant",
                    content: .text(""),
                    toolCalls: toolCalls(from: invocation)
                ),
                finishReason: "tool_calls"
            )],
            usage: OpenAIModels.Usage(
                promptTokens: promptTokens,
                completionTokens: completionTokens,
                totalTokens: promptTokens + completionTokens,
                xQueueWaitMs: invocation.queueWaitMs,
                promptTokensDetails: (invocation.cachedTokens ?? 0) > 0
                    ? .init(cachedTokens: invocation.cachedTokens ?? 0)
                    : nil
            )
        )
    }

    func makeChatChunkStream(
        eventStream: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        id: String,
        created: Int64,
        model: String
    ) -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await forwardChatChunks(from: eventStream, to: continuation, id: id, created: created, model: model)
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func forwardChatChunks(
        from eventStream: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        to continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        id: String,
        created: Int64,
        model: String
    ) async {
        var state = ChatStreamContext(id: id, created: created, model: model, streamStartedAt: Date())
        guard yieldChunk(to: continuation, state: state, delta: .init(role: "assistant")) else { return }
        do {
            for try await event in eventStream {
                try Task.checkCancellation()
                if case let .generationStats(stats) = event {
                    await speculativeDiagnostics.recordGenerationStats(stats)
                }
                guard handleChatEvent(event, state: &state, continuation: continuation) else {
                    if case .toolInvocation = event, let first = state.toolInvocations.first {
                        throw ServiceToolInvocation(
                            toolName: first.toolName,
                            jsonArguments: first.jsonArguments,
                            toolCallId: first.toolCallId,
                            toolInvocations: state.toolInvocations
                        )
                    }
                    return
                }
            }
            continuation.finish()
        } catch is CancellationError {
            continuation.finish()
        } catch let invocation as ServiceToolInvocation {
            let calls = toolCalls(from: invocation, fallback: state.toolInvocations)
            guard yieldChunk(
                to: continuation,
                state: state,
                delta: .init(toolCalls: calls),
                finishReason: "tool_calls"
            ) else {
                return
            }
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private func handleChatEvent(
        _ event: ModelRuntimeEvent,
        state: inout ChatStreamContext,
        continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation
    ) -> Bool {
        switch event {
        case let .scheduling(waitMs):
            state.queueWaitMs = waitMs
            return true
        case let .tokens(token):
            recordTTFTIfNeeded(streamStartedAt: state.streamStartedAt, recordedTTFT: &state.recordedTTFT)
            let logprobs = state.pendingLogprobs.isEmpty ? nil : Self.makeChoiceLogprobs(from: state.pendingLogprobs)
            state.pendingLogprobs.removeAll()
            return yieldChunk(to: continuation, state: state, delta: .init(content: token), logprobs: logprobs)
        case .reasoning:
            recordTTFTIfNeeded(streamStartedAt: state.streamStartedAt, recordedTTFT: &state.recordedTTFT)
            return true
        case let .toolInvocation(name, argsJSON):
            state.toolInvocations.append(ServiceToolInvocation(toolName: name, jsonArguments: argsJSON))
            return false
        case .rejectedToolCall:
            state.rejectedToolCalls += 1
            return true
        case let .usage(promptTokens, completionTokens, cachedTokens, loopDetected):
            let usage = OpenAIModels.Usage(
                promptTokens: promptTokens,
                completionTokens: completionTokens,
                totalTokens: promptTokens + completionTokens,
                xLoopDetected: loopDetected ? true : nil,
                xQueueWaitMs: state.queueWaitMs,
                xRejectedToolCalls: state.rejectedToolCalls > 0 ? state.rejectedToolCalls : nil,
                promptTokensDetails: cachedTokens > 0 ? .init(cachedTokens: cachedTokens) : nil
            )
            return yieldChunk(to: continuation, state: state, delta: .init(), finishReason: "stop", usage: usage)
        case let .tokenLogprobs(data):
            state.pendingLogprobs.append(data)
            return true
        case .generationStats:
            return true
        }
    }

    private func recordTTFTIfNeeded(streamStartedAt: Date, recordedTTFT: inout Bool) {
        guard !recordedTTFT else { return }
        recordedTTFT = true
        let ttftMs = Date().timeIntervalSince(streamStartedAt) * 1000
        Task { await latencyTracker.recordTTFT(milliseconds: ttftMs) }
    }

    private func toolCalls(
        from invocation: ServiceToolInvocation,
        fallback: [ServiceToolInvocation] = []
    ) -> [OpenAIModels.ToolCall] {
        let invocations = invocation.toolInvocations ?? (fallback.isEmpty ? [invocation] : fallback)
        return invocations.map { item in
            OpenAIModels.ToolCall(
                id: item.toolCallId ?? "call_\(UUID().uuidString.prefix(8))",
                function: .init(name: item.toolName, arguments: item.jsonArguments)
            )
        }
    }

    private static func makeChoiceLogprobs(from entries: [TokenLogprobData]) -> OpenAIModels.ChoiceLogprobs {
        OpenAIModels.ChoiceLogprobs(content: entries.map { data in
            OpenAIModels.TokenLogprob(
                token: data.token,
                logprob: data.logprob,
                bytes: nil,
                topLogprobs: data.topLogprobs.map { OpenAIModels.TopLogprob(token: $0.token, logprob: $0.logprob) }
            )
        })
    }

    private func yieldChunk(
        to continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        state: ChatStreamContext,
        delta: OpenAIModels.Delta,
        finishReason: String? = nil,
        usage: OpenAIModels.Usage? = nil,
        logprobs: OpenAIModels.ChoiceLogprobs? = nil
    ) -> Bool {
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: state.id,
            created: state.created,
            model: state.model,
            choices: [OpenAIModels.ChunkChoice(index: 0, delta: delta, finishReason: finishReason, logprobs: logprobs)],
            usage: usage
        )
        if case .terminated = continuation.yield(chunk) {
            return false
        }
        return true
    }

    func makeNormalizedEventStream(
        eventStream: AsyncThrowingStream<ModelRuntimeEvent, Error>
    ) -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await forwardNormalizedEvents(from: eventStream, to: continuation)
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func forwardNormalizedEvents(
        from eventStream: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        to continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) async {
        var recordedTTFT = false
        let streamStartedAt = Date()
        do {
            for try await event in eventStream {
                try Task.checkCancellation()
                if case let .generationStats(stats) = event {
                    await speculativeDiagnostics.recordGenerationStats(stats)
                }
                guard
                    propagateNormalizedRuntimeEvent(
                        event,
                        streamStartedAt: streamStartedAt,
                        recordedTTFT: &recordedTTFT,
                        to: continuation
                    ) else { return }
            }
            guard yieldNormalizedEvent(.finish(reason: "stop"), to: continuation) else { return }
            continuation.finish()
        } catch is CancellationError {
            continuation.finish()
        } catch let invocation as ServiceToolInvocation {
            let event = NormalizedStreamEvent.toolInvocation(
                name: invocation.toolName,
                argsJSON: invocation.jsonArguments
            )
            guard yieldNormalizedEvent(event, to: continuation) else { return }
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private func propagateNormalizedRuntimeEvent(
        _ event: ModelRuntimeEvent,
        streamStartedAt: Date,
        recordedTTFT: inout Bool,
        to continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) -> Bool {
        if case .scheduling = event { return true }
        if case .tokens = event {
            recordTTFTIfNeeded(streamStartedAt: streamStartedAt, recordedTTFT: &recordedTTFT)
        } else if case .reasoning = event {
            recordTTFTIfNeeded(streamStartedAt: streamStartedAt, recordedTTFT: &recordedTTFT)
        }
        return yieldNormalizedEvent(from: event, to: continuation)
    }

    private func yieldNormalizedEvent(
        from event: ModelRuntimeEvent,
        to continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) -> Bool {
        switch event {
        case .scheduling:
            true
        case let .usage(promptTokens, completionTokens, cachedTokens, loopDetected):
            yieldNormalizedEvent(
                .usage(
                    promptTokens: promptTokens,
                    completionTokens: completionTokens,
                    cachedTokens: cachedTokens,
                    loopDetected: loopDetected
                ),
                to: continuation
            )
        default:
            event.normalized.map { yieldNormalizedEvent($0, to: continuation) } ?? true
        }
    }

    private func yieldNormalizedEvent(
        _ event: NormalizedStreamEvent,
        to continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) -> Bool {
        if case .terminated = continuation.yield(event) {
            withUnsafeCurrentTask { $0?.cancel() }
            return false
        }
        return true
    }
}
