import Foundation
import LLMServerModels

extension MLXService {
    private struct ChatStreamContext {
        let id: String
        let created: Int64
        let model: String
        let streamStartedAt: Date
        var toolInvocations: [ToolInvocation] = []
        var pendingLogprobs: [TokenLogprobData] = []
        var queueWaitMs: Double?
        var rejectedToolCalls = 0
        var recordedTTFT = false
        var emittedToolCalls = false
        var finishReason = "stop"
        var metrics: StreamMetricsState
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
                finishReason: result.finishReason,
                logprobs: result.logprobs.isEmpty ? nil : Self.makeChoiceLogprobs(from: result.logprobs)
            )],
            usage: Self.makeUsage(from: result)
        )
    }

    func toolCallCompletionResponse(
        from result: UsageResult,
        model: String
    ) -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-\(UUID().uuidString.prefix(8))",
            created: Int64(Date().timeIntervalSince1970),
            model: model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: OpenAIModels.ChatMessage(
                    role: "assistant",
                    content: .text(""),
                    toolCalls: toolCalls(from: result.toolInvocations),
                    reasoningContent: result.reasoningText.isEmpty ? nil : result.reasoningText
                ),
                finishReason: "tool_calls"
            )],
            usage: Self.makeUsage(from: result)
        )
    }

    private static func makeUsage(from result: UsageResult) -> OpenAIModels.Usage {
        OpenAIModels.Usage(
            promptTokens: result.promptTokens,
            completionTokens: result.completionTokens,
            totalTokens: result.promptTokens + result.completionTokens,
            xLoopDetected: result.loopDetected ? true : nil,
            xQueueWaitMs: result.queueWaitMs,
            xRejectedToolCalls: result.rejectedToolCalls,
            promptTokensDetails: result.cachedTokens > 0 ? .init(cachedTokens: result.cachedTokens) : nil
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
        let startedAt = Date()
        var state = ChatStreamContext(
            id: id,
            created: created,
            model: model,
            streamStartedAt: startedAt,
            metrics: StreamMetricsState(id: UUID(), model: model, startedAt: startedAt)
        )
        await metricsCollector.beginRequest(id: state.metrics.id, model: model, startedAt: startedAt)
        guard yieldChunk(to: continuation, state: state, delta: .init(role: "assistant")) else {
            await metricsCollector.abortRequest(id: state.metrics.id, model: model, cancelled: true)
            return
        }
        do {
            for try await event in eventStream {
                try Task.checkCancellation()
                await observeStreamEvent(event, state: &state.metrics)
                guard handleChatEvent(event, state: &state, continuation: continuation) else {
                    await finalizeStreamMetrics(state.metrics, status: .cancelled)
                    return
                }
            }
            if !state.toolInvocations.isEmpty, !state.emittedToolCalls {
                let calls = toolCalls(from: state.toolInvocations, includeIndex: true)
                guard yieldChunk(
                    to: continuation,
                    state: state,
                    delta: .init(toolCalls: calls),
                    finishReason: "tool_calls"
                ) else {
                    await finalizeStreamMetrics(state.metrics, status: .cancelled)
                    return
                }
            }
            await finalizeStreamMetrics(state.metrics, status: .ok)
            continuation.finish()
        } catch is CancellationError {
            await finalizeStreamMetrics(state.metrics, status: .cancelled)
            continuation.finish()
        } catch {
            await finalizeStreamMetrics(state.metrics, status: .error)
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
            recordTTFTIfNeeded(streamStartedAt: state.streamStartedAt, recordedTTFT: &state.recordedTTFT)
            state.toolInvocations.append(ToolInvocation(toolName: name, jsonArguments: argsJSON))
            return true
        case .rejectedToolCall:
            state.rejectedToolCalls += 1
            return true
        case let .finish(reason):
            state.finishReason = reason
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
            if !state.toolInvocations.isEmpty {
                state.emittedToolCalls = true
                let calls = toolCalls(from: state.toolInvocations, includeIndex: true)
                return yieldChunk(
                    to: continuation,
                    state: state,
                    delta: .init(toolCalls: calls),
                    finishReason: "tool_calls",
                    usage: usage
                )
            }
            return yieldChunk(
                to: continuation,
                state: state,
                delta: .init(),
                finishReason: state.finishReason,
                usage: usage
            )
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
        from invocations: [ToolInvocation],
        includeIndex: Bool = false
    ) -> [OpenAIModels.ToolCall] {
        invocations.enumerated().map { offset, item in
            OpenAIModels.ToolCall(
                index: includeIndex ? offset : nil,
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
        eventStream: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        model: String = ""
    ) -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await forwardNormalizedEvents(from: eventStream, model: model, to: continuation)
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func forwardNormalizedEvents(
        from eventStream: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        model: String,
        to continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) async {
        var recordedTTFT = false
        var finishReason = "stop"
        let streamStartedAt = Date()
        var metrics = StreamMetricsState(id: UUID(), model: model, startedAt: streamStartedAt)
        await metricsCollector.beginRequest(id: metrics.id, model: model, startedAt: streamStartedAt)
        do {
            for try await event in eventStream {
                try Task.checkCancellation()
                await observeStreamEvent(event, state: &metrics)
                if case let .finish(reason) = event {
                    finishReason = reason
                    continue
                }
                guard
                    propagateNormalizedRuntimeEvent(
                        event,
                        streamStartedAt: streamStartedAt,
                        recordedTTFT: &recordedTTFT,
                        to: continuation
                    ) else
                {
                    await finalizeStreamMetrics(metrics, status: .cancelled)
                    return
                }
            }
            guard yieldNormalizedEvent(.finish(reason: finishReason), to: continuation) else {
                await finalizeStreamMetrics(metrics, status: .cancelled)
                return
            }
            await finalizeStreamMetrics(metrics, status: .ok)
            continuation.finish()
        } catch is CancellationError {
            await finalizeStreamMetrics(metrics, status: .cancelled)
            continuation.finish()
        } catch {
            await finalizeStreamMetrics(metrics, status: .error)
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
        event.normalized.map { yieldNormalizedEvent($0, to: continuation) } ?? true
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
