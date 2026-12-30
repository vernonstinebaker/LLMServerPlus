import Foundation
import LLMServerModels
import MLX
@preconcurrency import MLXLMCommon

extension MLXGenerationBackend {
    static func attributingPromptTokens(
        _ source: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        promptTokens: Int
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var completionTokens = 0
                var sawNaturalUsage = false
                do {
                    for try await event in source {
                        if case .tokens = event { completionTokens += 1 }
                        if case .usage = event { sawNaturalUsage = true }
                        continuation.yield(event)
                    }
                } catch is CancellationError {
                    // Cancellation must preserve token attribution.
                } catch {
                    if !sawNaturalUsage {
                        continuation.yield(.usage(promptTokens: promptTokens, completionTokens: completionTokens))
                    }
                    continuation.finish(throwing: error)
                    return
                }
                if !sawNaturalUsage {
                    continuation.yield(.usage(promptTokens: promptTokens, completionTokens: completionTokens))
                }
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    static func usageCounts(from info: GenerateCompletionInfo) -> TokenUsageCounts {
        TokenUsageCounts(
            promptTokens: info.totalPromptTokenCount,
            completionTokens: info.generationTokenCount,
            cachedTokens: info.cachedPromptTokenCount
        )
    }

    static func finishReason(from stopReason: GenerateStopReason) -> String {
        switch stopReason {
        case .length: "length"
        case .stop, .steered, .interrupted, .cancelled: "stop"
        }
    }

    private static func runtimeEvents(from event: Generation) -> [ModelRuntimeEvent] {
        switch event {
        case let .chunk(text): [.tokens(text)]
        case let .reasoning(text): [.reasoning(text)]
        case let .toolCall(call):
            [.toolInvocation(name: call.function.name, argsJSON: encodedToolArgs(call))]
        case let .rejectedToolCall(rejection):
            [.rejectedToolCall(reason: rejection.reason.rawValue, toolName: rejection.toolName)]
        case .steering: []
        case let .info(info):
            [
                .finish(reason: finishReason(from: info.stopReason)),
                .usage(
                    promptTokens: info.totalPromptTokenCount,
                    completionTokens: info.generationTokenCount,
                    cachedTokens: info.cachedPromptTokenCount
                ),
                .generationStats(GenerationRuntimeStats(info: info))
            ]
        }
    }

    private static func encodedToolArgs(_ call: MLXLMCommon.ToolCall) -> String {
        let data = try? JSONSerialization.data(
            withJSONObject: call.function.arguments.mapValues(\.anyValue),
            options: [.sortedKeys]
        )
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    func streamRuntimeEvents(
        from genStream: AsyncStream<Generation>,
        gateToken: UUID? = nil
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (output, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let forwardTask = Task {
            for await event in genStream {
                for mapped in Self.runtimeEvents(from: event) {
                    if case .terminated = continuation.yield(mapped) { break }
                }
            }
            if let gateToken {
                await directGenerationGate.release(token: gateToken)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in forwardTask.cancel() }
        return output
    }

    func streamSessionEvents(
        _ stream: AsyncThrowingStream<Generation, Error>,
        key: String,
        gateToken: UUID
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (output, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let forwardTask = Task {
            var assistantText = ""
            var toolCalls: [SessionMessageSignature.ToolCallIdentity] = []
            var sawInfo = false
            var consumerTerminated = false
            do {
                outer: for try await event in stream {
                    if case let .chunk(text) = event { assistantText += text }
                    if case .info = event { sawInfo = true }
                    if case let .toolCall(call) = event {
                        toolCalls.append(.init(name: call.function.name, argumentsJSON: Self.encodedToolArgs(call)))
                    }
                    for mapped in Self.runtimeEvents(from: event) {
                        if case .terminated = continuation.yield(mapped) {
                            consumerTerminated = true
                            break outer
                        }
                    }
                }
                if sawInfo, !Task.isCancelled, !consumerTerminated {
                    await sessionCache.finish(key: key, assistantText: assistantText, toolCalls: toolCalls)
                    let outcome = await sessionCache.lastRecordedOutcome()
                    prefixCacheTracker.recordCarriedOutcome(reused: outcome == "reuse")
                } else {
                    await sessionCache.fail(key: key)
                }
                await carriedSessionLane.release(key: key)
                await directGenerationGate.release(token: gateToken)
                continuation.finish()
            } catch {
                await sessionCache.fail(key: key)
                await carriedSessionLane.release(key: key)
                await directGenerationGate.release(token: gateToken)
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { @Sendable _ in forwardTask.cancel() }
        return output
    }

    func streamPreambleSessionEvents(
        _ stream: AsyncThrowingStream<Generation, Error>,
        session: SendableChatSession,
        anchorRequest: PreambleAnchorRequest,
        wasHit: Bool,
        gateToken: UUID
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (output, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let forwardTask = Task {
            var sawInfo = false
            var consumerTerminated = false
            do {
                outer: for try await event in stream {
                    if case .info = event { sawInfo = true }
                    for mapped in Self.runtimeEvents(from: event) {
                        if case .terminated = continuation.yield(mapped) {
                            consumerTerminated = true
                            break outer
                        }
                    }
                }
                if sawInfo, !Task.isCancelled, !consumerTerminated {
                    await preambleCache.record(from: session, request: anchorRequest)
                    prefixCacheTracker.recordCarriedOutcome(reused: wasHit)
                }
                await session.value.clear()
                await directGenerationGate.release(token: gateToken)
                continuation.finish()
            } catch {
                await session.value.clear()
                await directGenerationGate.release(token: gateToken)
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { @Sendable _ in forwardTask.cancel() }
        return output
    }

    func attachCacheCommit(
        to stream: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        modelName: String,
        sessionId: String?,
        cacheHint: String?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (output, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let maxCaches = prefixCachePolicy.maxPrefixCachesPerModel
        let task = Task {
            do {
                for try await event in stream {
                    if case .terminated = continuation.yield(event) { break }
                }
                if !Task.isCancelled {
                    prefixCacheTracker.commit(
                        modelName: modelName,
                        sessionId: sessionId,
                        cacheHint: cacheHint,
                        maxPrefixCachesPerModel: maxCaches
                    )
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { @Sendable _ in task.cancel() }
        return output
    }

    func resolveGenerationParameters(
        _ parameters: GenerationParameters,
        messages: [OpenAIModels.ChatMessage],
        tools: [OpenAIModels.ToolDefinition],
        container: ModelContainer
    ) async -> GenerationParameters {
        guard parameters.cacheHint == nil else { return parameters }
        let systemContent = messages.first { $0.role == "system" }?.textContent ?? ""
        let toolNames = tools.map(\.function.name)
        let prefixTokens: [Int] = if prefixCachePolicy.maxPrefixKeyTokens > 0, container.cacheCoordinator != nil {
            await (try? Self.tokenizeMessages(
                container: container,
                messages: mapOpenAIChatToMLX(messages),
                toolsSpec: makeTokenizerTools(tools: tools, toolChoice: nil)
            )) ?? []
        } else {
            []
        }
        let cacheHint = PrefixCacheKeyBuilder.cacheKey(
            systemContent: systemContent,
            toolNames: toolNames,
            prefixTokens: prefixTokens,
            policy: prefixCachePolicy
        )
        return parameters.with(cacheHint: .some(cacheHint))
    }

    private static func tokenizeMessages(
        container: ModelContainer,
        messages: [MLXLMCommon.Chat.Message],
        toolsSpec: [[String: any Sendable]]?
    ) async throws -> [Int] {
        let capturedMessages = messages
        let capturedToolsSpec = toolsSpec
        return try await container.perform { context in
            let fullInput = MLXLMCommon.UserInput(chat: capturedMessages, processing: .init(), tools: capturedToolsSpec)
            let lmInput = try await context.processor.prepare(input: fullInput)
            return lmInput.text.tokens.asArray(Int.self)
        }
    }

    static func mappedDraftStrategy(parameters: GenerationParameters) -> (MLXLMCommon.DraftStrategy?, Int?) {
        guard let strategy = parameters.draftStrategy else { return (nil, nil) }
        switch strategy {
        case let .dflash(blockSize):
            guard let path = parameters.draftModelPath else { return (nil, nil) }
            return (.dflash(drafterPath: URL(fileURLWithPath: path), blockSize: blockSize), nil)
        case let .ddtree(budget, blockSize):
            guard let path = parameters.draftModelPath else { return (nil, nil) }
            return (
                .ddtree(drafterPath: URL(fileURLWithPath: path), branchingBudget: budget, blockSize: blockSize),
                nil
            )
        case let .dflash2(drafterPath, blockSize):
            guard
                parameters.thinking?.isEnabled != true,
                parameters.thinkingBudgetTokens == nil else { return (nil, nil) }
            return (.dflash2(drafterPath: URL(fileURLWithPath: drafterPath), blockSize: blockSize), nil)
        case let .mtp(blockSize):
            return (nil, blockSize)
        case .autoregressive:
            return (nil, nil)
        }
    }

    static func routesToDirectGeneration(draftStrategy: DraftStrategy?, thinkingBudgetTokens: Int?) -> Bool {
        if thinkingBudgetTokens != nil { return true }
        switch draftStrategy {
        case .mtp, .dflash, .ddtree, .dflash2: return true
        default: return false
        }
    }
}
