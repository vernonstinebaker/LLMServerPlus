import Foundation
import LLMServerModels

private struct ModelQuantizationConfig: Decodable {
    struct Quantization: Decodable {
        let bits: Int?
    }

    let quantization: Quantization?
}

public final class MLXService: ModelService, @unchecked Sendable {
    private let discovery: ModelDiscovery
    private let runtime: any ModelRuntimeServing
    private let modelsDirectory: String

    public init(
        modelsDirectory: String,
        discovery: ModelDiscovery = ModelDiscovery(),
        runtime: (any ModelRuntimeServing)? = nil,
        maxConcurrentInferenceSlots: Int = 1,
        maxInferenceQueueDepth: Int = 10,
        idleTimeoutSeconds: Int = 0,
        maxCachedModels: Int = 1,
        kvCachePolicy: KVCachePolicy = .auto,
        localTopP: Float? = nil,
        localKVBits: Int? = nil,
        localKVGroupSize: Int? = nil,
        localQuantizedKVStart: Int? = nil,
        localMaxKVSize: Int? = nil,
        localPrefillStepSize: Int? = nil
    ) {
        self.discovery = discovery
        if let runtime {
            self.runtime = runtime
        } else {
            let backend = MLXGenerationBackend(
                idleTimeoutSeconds: idleTimeoutSeconds,
                maxCachedModels: maxCachedModels,
                kvCachePolicy: kvCachePolicy,
                runtimeOverrides: .init(
                    topP: localTopP,
                    kvBits: localKVBits,
                    kvGroup: localKVGroupSize,
                    quantStart: localQuantizedKVStart,
                    maxKV: localMaxKVSize,
                    prefillStep: localPrefillStepSize
                )
            )
            self.runtime = ModelRuntime(
                generationBackend: backend,
                maxConcurrentSlots: maxConcurrentInferenceSlots,
                maxQueueDepth: maxInferenceQueueDepth
            )
        }
        self.modelsDirectory = modelsDirectory
    }

    public func listModels() async -> [ModelInfo] {
        discovery.scanModels(at: modelsDirectory)
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        guard let modelPath = resolveModelPath(request.model) else {
            throw MLXServiceError.modelNotFound(request.model)
        }
        try validateModelConfig(at: modelPath)

        let generation = GenerationParameters(
            temperature: Float(request.temperature ?? 0.7),
            maxTokens: request.maxTokens ?? 2048,
            topPOverride: request.topP.map(Float.init),
            topKOverride: request.topK,
            minPOverride: request.minP.map(Float.init),
            repetitionPenalty: request.repetitionPenalty.map(Float.init),
            presencePenalty: request.presencePenalty.map(Float.init),
            frequencyPenalty: request.frequencyPenalty.map(Float.init),
            sessionId: request.sessionId,
            draftModelId: request.draftStrategy.map { _ in request.drafterPath } ?? request.draftModel,
            draftModelPath: request.draftStrategy.map { _ in request.drafterPath }
                ?? request.draftModel.flatMap { resolveModelPath($0) },
            numDraftTokens: request.numDraftTokens ?? 2,
            topLogprobs: request.topLogprobs,
            enableThinking: request.includeReasoning,
            draftStrategy: Self.draftStrategy(for: request)
        )

        do {
            let result = try await runtime.respondWithToolsAndUsage(
                modelPath: modelPath,
                modelName: request.model,
                messages: request.messages,
                generation: generation,
                stopSequences: request.stop ?? [],
                tools: request.tools ?? [],
                toolChoice: request.toolChoice?.runtimeChoice
            )

            let choiceLogprobs: OpenAIModels.ChoiceLogprobs? = result.logprobs.isEmpty ? nil :
                OpenAIModels.ChoiceLogprobs(content: result.logprobs.map { data in
                    OpenAIModels.TokenLogprob(
                        token: data.token,
                        logprob: data.logprob,
                        bytes: nil,
                        topLogprobs: data.topLogprobs.map { e in
                            OpenAIModels.TopLogprob(token: e.token, logprob: e.logprob)
                        }
                    )
                })

            return OpenAIModels.ChatCompletionResponse(
                id: "chatcmpl-\(UUID().uuidString.prefix(8))",
                created: Int64(Date().timeIntervalSince1970),
                model: request.model,
                choices: [OpenAIModels.Choice(
                    index: 0,
                    message: OpenAIModels.ChatMessage(
                        role: "assistant",
                        content: .text(result.text),
                        reasoningContent: result.reasoningText.isEmpty ? nil : result.reasoningText
                    ),
                    finishReason: "stop",
                    logprobs: choiceLogprobs
                )],
                usage: OpenAIModels.Usage(
                    promptTokens: result.promptTokens,
                    completionTokens: result.completionTokens,
                    totalTokens: result.promptTokens + result.completionTokens,
                    xLoopDetected: result.loopDetected ? true : nil,
                    promptTokensDetails: result.cachedTokens > 0 ? .init(cachedTokens: result.cachedTokens) : nil
                )
            )
        } catch let invocation as ServiceToolInvocation {
            let toolCalls = toolCalls(from: invocation)
            return OpenAIModels.ChatCompletionResponse(
                id: "chatcmpl-\(UUID().uuidString.prefix(8))",
                created: Int64(Date().timeIntervalSince1970),
                model: request.model,
                choices: [OpenAIModels.Choice(
                    index: 0,
                    message: OpenAIModels.ChatMessage(
                        role: "assistant",
                        content: .text(""),
                        toolCalls: toolCalls
                    ),
                    finishReason: "tool_calls"
                )],
                usage: OpenAIModels.Usage(promptTokens: 0, completionTokens: 0, totalTokens: 0)
            )
        }
    }

    public func streamChat(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        guard let modelPath = resolveModelPath(request.model) else {
            throw MLXServiceError.modelNotFound(request.model)
        }
        try validateModelConfig(at: modelPath)

        let eventStream = try await runtime.streamEventsWithTools(
            modelPath: modelPath,
            modelName: request.model,
            messages: request.messages,
            generation: GenerationParameters(
                temperature: Float(request.temperature ?? 0.7),
                maxTokens: request.maxTokens ?? 2048,
                topPOverride: request.topP.map(Float.init),
                topKOverride: request.topK,
                minPOverride: request.minP.map(Float.init),
                repetitionPenalty: request.repetitionPenalty.map(Float.init),
                presencePenalty: request.presencePenalty.map(Float.init),
                frequencyPenalty: request.frequencyPenalty.map(Float.init),
                sessionId: request.sessionId,
                draftModelId: request.draftStrategy.map { _ in request.drafterPath } ?? request.draftModel,
                draftModelPath: request.draftStrategy.map { _ in request.drafterPath }
                    ?? request.draftModel.flatMap { resolveModelPath($0) },
                numDraftTokens: request.numDraftTokens ?? 2,
                topLogprobs: request.topLogprobs,
                enableThinking: request.includeReasoning,
                draftStrategy: Self.draftStrategy(for: request)
            ),
            stopSequences: request.stop ?? [],
            tools: request.tools ?? [],
            toolChoice: request.toolChoice?.runtimeChoice
        )

        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)
        let model = request.model
        return makeChatChunkStream(eventStream: eventStream, id: id, created: created, model: model)
    }

    public func streamNormalizedEvents(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
        guard let modelPath = resolveModelPath(request.model) else {
            throw MLXServiceError.modelNotFound(request.model)
        }
        try validateModelConfig(at: modelPath)

        let eventStream = try await runtime.streamEventsWithTools(
            modelPath: modelPath,
            modelName: request.model,
            messages: request.messages,
            generation: GenerationParameters(
                temperature: Float(request.temperature ?? 0.7),
                maxTokens: request.maxTokens ?? 2048,
                topPOverride: request.topP.map(Float.init),
                topKOverride: request.topK,
                minPOverride: request.minP.map(Float.init),
                repetitionPenalty: request.repetitionPenalty.map(Float.init),
                presencePenalty: request.presencePenalty.map(Float.init),
                frequencyPenalty: request.frequencyPenalty.map(Float.init),
                sessionId: request.sessionId,
                draftModelId: request.draftModel,
                draftModelPath: request.draftModel.flatMap { resolveModelPath($0) },
                numDraftTokens: request.numDraftTokens ?? 2,
                topLogprobs: request.topLogprobs,
                enableThinking: request.includeReasoning
            ),
            stopSequences: request.stop ?? [],
            tools: request.tools ?? [],
            toolChoice: request.toolChoice?.runtimeChoice
        )
        return makeNormalizedEventStream(eventStream: eventStream)
    }

    public func queueDepth() async -> Int {
        await runtime.pendingQueueDepth()
    }

    public func pendingQueueDepth() async -> Int {
        await runtime.pendingQueueDepth()
    }

    public func activeSlotCount() async -> Int {
        await runtime.activeSlotCount()
    }

    public func queueCapacity() async -> Int {
        await runtime.queueCapacity()
    }

    public func slotCapacity() async -> Int {
        await runtime.slotCapacity()
    }

    public func queueStatusSnapshot() async -> QueueStatusSnapshot {
        await runtime.queueStatusSnapshot()
    }

    public func prefixCacheStats() async -> PrefixCacheStats {
        await runtime.prefixCacheStats()
    }

    private func resolveModelPath(_ modelID: String) -> String? {
        let parts = modelID.split(separator: "/").map(String.init)
        let url = parts.reduce(URL(fileURLWithPath: modelsDirectory)) { partial, component in
            partial.appendingPathComponent(component)
        }

        let rootPath = URL(fileURLWithPath: modelsDirectory).standardized.path
        let candidatePath = url.standardized.path
        guard candidatePath.hasPrefix(rootPath + "/") || candidatePath == rootPath else {
            return nil
        }

        guard discovery.isValidModel(at: url) else {
            return nil
        }

        return candidatePath
    }

    private func validateModelConfig(at path: String) throws {
        let configURL = URL(fileURLWithPath: path).appendingPathComponent("config.json")
        guard
            let data = try? Data(contentsOf: configURL),
            let config = try? JSONDecoder.json5().decode(ModelQuantizationConfig.self, from: data),
            let bits = config.quantization?.bits else
        {
            return
        }
        let supported = [2, 3, 4, 5, 6, 8]
        guard supported.contains(bits) else {
            throw MLXServiceError.unsupportedQuantization(bits)
        }
    }

    private func makeChatChunkStream(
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
        guard yieldChatChunk(to: continuation, id: id, created: created, model: model, delta: .init(role: "assistant")) else {
            return
        }

        var toolInvocations: [ServiceToolInvocation] = []
        var pendingLogprobs: [TokenLogprobData] = []
        do {
            for try await event in eventStream {
                try Task.checkCancellation()
                guard
                    handleChatEvent(
                        event,
                        continuation: continuation,
                        id: id,
                        created: created,
                        model: model,
                        toolInvocations: &toolInvocations,
                        pendingLogprobs: &pendingLogprobs
                    ) else
                {
                    if case .toolInvocation = event {
                        guard let firstInvocation = toolInvocations.first else { return }
                        throw ServiceToolInvocation(
                            toolName: firstInvocation.toolName,
                            jsonArguments: firstInvocation.jsonArguments,
                            toolCallId: firstInvocation.toolCallId,
                            toolInvocations: toolInvocations
                        )
                    }
                    return
                }
            }
            continuation.finish()
        } catch is CancellationError {
            continuation.finish()
        } catch let invocation as ServiceToolInvocation {
            guard
                yieldToolInvocationChunk(
                    invocation,
                    to: continuation,
                    id: id,
                    created: created,
                    model: model,
                    toolInvocations: toolInvocations
                ) else
            {
                return
            }
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private func handleChatEvent(
        _ event: ModelRuntimeEvent,
        continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        id: String,
        created: Int64,
        model: String,
        toolInvocations: inout [ServiceToolInvocation],
        pendingLogprobs: inout [TokenLogprobData]
    ) -> Bool {
        switch event {
        case let .tokens(token):
            let logprobs = pendingLogprobs.isEmpty ? nil : buildChoiceLogprobs(from: &pendingLogprobs)
            return yieldChatChunk(
                to: continuation,
                id: id,
                created: created,
                model: model,
                delta: .init(content: token),
                logprobs: logprobs
            )
        case .reasoning:
            return true
        case let .toolInvocation(name, argsJSON):
            toolInvocations.append(ServiceToolInvocation(toolName: name, jsonArguments: argsJSON))
            return false
        case let .usage(promptTokens, completionTokens, cachedTokens, loopDetected):
            let usage = OpenAIModels.Usage(
                promptTokens: promptTokens,
                completionTokens: completionTokens,
                totalTokens: promptTokens + completionTokens,
                xLoopDetected: loopDetected ? true : nil,
                promptTokensDetails: cachedTokens > 0 ? .init(cachedTokens: cachedTokens) : nil
            )
            return yieldChatChunk(
                to: continuation,
                id: id,
                created: created,
                model: model,
                delta: .init(),
                finishReason: "stop",
                usage: usage
            )
        case let .tokenLogprobs(data):
            pendingLogprobs.append(data)
            return true
        }
    }

    private func yieldToolInvocationChunk(
        _ invocation: ServiceToolInvocation,
        to continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        id: String,
        created: Int64,
        model: String,
        toolInvocations: [ServiceToolInvocation]
    ) -> Bool {
        yieldChatChunk(
            to: continuation,
            id: id,
            created: created,
            model: model,
            delta: .init(toolCalls: toolCalls(from: invocation, fallback: toolInvocations)),
            finishReason: "tool_calls"
        )
    }

    private static func draftStrategy(for request: OpenAIModels.ChatCompletionRequest)
        -> DraftStrategy?
    {
        guard let ds = request.draftStrategy else { return nil }
        switch ds {
        case "dflash":
            return .dflash(blockSize: request.blockSize ?? 4)
        case "ddtree":
            return .ddtree(
                branchingBudget: request.branchingBudget ?? 16,
                blockSize: request.blockSize ?? 4
            )
        default:
            return nil
        }
    }

    private func toolCalls(
        from invocation: ServiceToolInvocation,
        fallback: [ServiceToolInvocation] = []
    ) -> [OpenAIModels.ToolCall] {
        let invocations = invocation.toolInvocations ?? (fallback.isEmpty ? [invocation] : fallback)
        return invocations.map { toolInvocation in
            OpenAIModels.ToolCall(
                id: toolInvocation.toolCallId ?? "call_\(UUID().uuidString.prefix(8))",
                function: .init(name: toolInvocation.toolName, arguments: toolInvocation.jsonArguments)
            )
        }
    }

    private func buildChoiceLogprobs(from pending: inout [TokenLogprobData]) -> OpenAIModels.ChoiceLogprobs {
        let content = pending.map { data in
            OpenAIModels.TokenLogprob(
                token: data.token,
                logprob: data.logprob,
                bytes: nil,
                topLogprobs: data.topLogprobs.map { e in
                    OpenAIModels.TopLogprob(token: e.token, logprob: e.logprob)
                }
            )
        }
        pending.removeAll()
        return OpenAIModels.ChoiceLogprobs(content: content)
    }

    private func yieldChatChunk(
        to continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        id: String,
        created: Int64,
        model: String,
        delta: OpenAIModels.Delta,
        finishReason: String? = nil,
        usage: OpenAIModels.Usage? = nil,
        logprobs: OpenAIModels.ChoiceLogprobs? = nil
    ) -> Bool {
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: id,
            created: created,
            model: model,
            choices: [OpenAIModels.ChunkChoice(index: 0, delta: delta, finishReason: finishReason, logprobs: logprobs)],
            usage: usage
        )
        if case .terminated = continuation.yield(chunk) {
            return false
        }
        return true
    }

    private func makeNormalizedEventStream(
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
        do {
            for try await event in eventStream {
                try Task.checkCancellation()
                guard yieldNormalizedEvent(from: event, to: continuation) else {
                    return
                }
            }
            guard yieldNormalizedEvent(.finish(reason: "stop"), to: continuation) else {
                return
            }
            continuation.finish()
        } catch is CancellationError {
            continuation.finish()
        } catch let invocation as ServiceToolInvocation {
            guard
                yieldNormalizedEvent(
                    .toolInvocation(name: invocation.toolName, argsJSON: invocation.jsonArguments),
                    to: continuation
                ) else
            {
                return
            }
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private func yieldNormalizedEvent(
        from event: ModelRuntimeEvent,
        to continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) -> Bool {
        switch event {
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
            return false
        }
        return true
    }
}

public enum MLXServiceError: Error, Sendable, Equatable, CustomStringConvertible {
    case modelNotFound(String)
    case unsupportedQuantization(Int)

    public var description: String {
        switch self {
        case let .modelNotFound(name):
            "Model not found: \(name)"
        case let .unsupportedQuantization(bits):
            "Model uses \(bits)-bit quantization which is not supported by MLX (supported: 2, 3, 4, 5, 6, 8)"
        }
    }
}
