import Foundation
import LLMServerModels
import MLX
@preconcurrency import MLXLMCommon

struct TokenUsageCounts: Equatable {
    let promptTokens: Int
    let completionTokens: Int
    let cachedTokens: Int
}

extension MLXGenerationBackend {
    private struct PreparedBatchGeneration {
        let request: GenerationRequest
        let container: ModelContainer
        let mlxMessages: [MLXLMCommon.Chat.Message]
        let stopSequences: [String]
        let toolsSpec: [[String: any Sendable]]?
        let toolSchemas: [[String: any Sendable]]?
        let thinkingContext: [String: any Sendable]?
    }

    private struct DirectGenerationInputs {
        let modelPath: String
        let modelName: String
        let container: ModelContainer
        let messages: [MLXLMCommon.Chat.Message]
        let genParams: GenerateParameters
        let toolsSpec: [[String: any Sendable]]?
        let toolSchemas: [[String: any Sendable]]?
        let thinkingContext: [String: any Sendable]?
        let mtpBlockSize: Int?
        let thinkingBudgetTokens: Int?
        let draftModelPath: String?
    }

    public nonisolated func generate(
        requestId _: String,
        request: GenerationRequest
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let task = Task {
            await self.markGenerationStarted(for: request.modelName)
            do {
                try await MLXInferenceStream.withDefaultStream { @Sendable in
                    let source = try await self.runGeneration(request)
                    for try await event in source {
                        continuation.yield(event)
                    }
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
            await self.markGenerationFinished(for: request.modelName)
        }
        continuation.onTermination = { @Sendable _ in task.cancel() }
        return stream
    }

    private func runGeneration(_ request: GenerationRequest) async throws
        -> AsyncThrowingStream<ModelRuntimeEvent, Error>
    {
        if Task.isCancelled {
            throw CancellationError()
        }
        let entry = try await loadContainer(modelPath: request.modelPath, name: request.modelName)
        let mlxMessages = mapOpenAIChatToMLX(request.messages)
        let toolsSpec = makeTokenizerTools(tools: request.tools, toolChoice: request.toolChoice)
        let toolSchemas = makeToolValidationSchemas(tools: request.tools, toolChoice: request.toolChoice)
        let stopSeqs = await effectiveStopSequences(
            request.stopSequences,
            tools: request.tools,
            toolCallFormat: entry.container.configuration.toolCallFormat
        )
        let reasoningConfig = await entry.container.configuration.reasoningConfig
        let thinkingContext: [String: any Sendable]? = thinkingTemplateContext(
            thinking: request.generation.thinking,
            reasoningConfig: reasoningConfig,
            reasoningEffort: request.generation.reasoningEffort
        )
        let resolvedParameters = await resolveGenerationParameters(
            request.generation,
            messages: request.messages,
            tools: request.tools,
            container: entry.container
        )
        prefixCacheTracker.recordLookup(
            modelName: request.modelName,
            sessionId: resolvedParameters.sessionId,
            cacheHint: resolvedParameters.cacheHint
        )

        let prepared = PreparedBatchGeneration(
            request: request.with(generation: resolvedParameters),
            container: entry.container,
            mlxMessages: mlxMessages,
            stopSequences: stopSeqs,
            toolsSpec: toolsSpec,
            toolSchemas: toolSchemas,
            thinkingContext: thinkingContext
        )
        let stream = try await generateWithBatchEngine(prepared)
        return attachCacheCommit(
            to: stream,
            modelName: request.modelName,
            sessionId: resolvedParameters.sessionId,
            cacheHint: resolvedParameters.cacheHint
        )
    }

    private func generateWithBatchEngine(
        _ prepared: PreparedBatchGeneration
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        var genParams = await configuredGenerateParameters(for: prepared)
        let (mappedStrategy, mtpBlockSize) = Self.mappedDraftStrategy(parameters: prepared.request.generation)
        genParams.draftStrategy = mappedStrategy
        #if DEBUG || ENABLE_TESTING
            lastAppliedDraftStrategy = prepared.request.generation.draftStrategy
        #endif

        let generation = prepared.request.generation
        let directInputs = DirectGenerationInputs(
            modelPath: prepared.request.modelPath,
            modelName: prepared.request.modelName,
            container: prepared.container,
            messages: prepared.mlxMessages,
            genParams: genParams,
            toolsSpec: prepared.toolsSpec,
            toolSchemas: prepared.toolSchemas,
            thinkingContext: prepared.thinkingContext,
            mtpBlockSize: mtpBlockSize,
            thinkingBudgetTokens: generation.thinkingBudgetTokens,
            draftModelPath: generation.draftModelPath
        )

        let explicitDraft = generation.draftStrategy != nil && !generation.draftStrategyFromProfile
        if generation.thinkingBudgetTokens != nil || explicitDraft {
            return try await generateDirect(directInputs)
        }
        if let carriedStream = await tryCarriedSessionStream(prepared: prepared, genParams: genParams) {
            return carriedStream
        }
        if
            !prepared.request.tools.isEmpty || generation.draftStrategy != nil
            || Self.isQwen4Model(modelName: prepared.request.modelName)
        {
            return try await generateDirect(directInputs)
        }

        let fullInput = MLXLMCommon.UserInput(
            chat: prepared.mlxMessages,
            processing: .init(),
            tools: prepared.toolsSpec,
            additionalContext: prepared.thinkingContext
        )
        let input = try await prepared.container.prepare(input: fullInput)
        let promptTokens = input.text.tokens.size
        try Self.validatePromptTokenCount(
            promptTokens,
            maxKVSize: genParams.maxKVSize,
            maxPromptTokens: maxPromptTokens
        )
        let engine = await getOrCreateBatchEngine(for: prepared.request.modelName, container: prepared.container)
        let stream = await engine.generate(input: input, parameters: genParams)
        return Self.attributingPromptTokens(streamRuntimeEvents(from: stream), promptTokens: promptTokens)
    }

    private func configuredGenerateParameters(for prepared: PreparedBatchGeneration) async -> GenerateParameters {
        let runtime = await getConfig()
        let parameters = prepared.request.generation
        var genParams = runtime.makeParameters(
            temperature: parameters.temperature ?? 0.7,
            maxTokens: parameters.maxTokens,
            topP: parameters.topPOverride,
            topK: parameters.topKOverride,
            minP: parameters.minPOverride,
            repetitionPenalty: parameters.repetitionPenalty,
            presencePenalty: parameters.presencePenalty,
            frequencyPenalty: parameters.frequencyPenalty,
            enableCompiledBatchDecode: maxConcurrentInferenceSlots == 1 || compiledDecodeMultiSlotEnabled
        )
        genParams.extraStopStrings = effectiveStopSequences(prepared.stopSequences, tools: prepared.request.tools)
        genParams.toolCallPolicy = Self.generationToolCallPolicy
        #if DEBUG || ENABLE_TESTING
            lastAppliedDraftStrategy = nil
        #endif
        let configName = await prepared.container.configuration.name
        if prepared.request.modelName.lowercased().contains("gemma-4") || configName.lowercased().contains("gemma-4") {
            genParams.enableCompiledBatchDecode = false
        }
        // Qwen4's QSA indexer needs every past key: the fork refuses a bounded
        // KV cache for it (Qwen4ExpModelInner.newCache throws
        // incompatibleCapacity), so the wired-limit-tuned capacity must not
        // reach this model. Same class of carve-out as gemma-4 above; exit
        // when the fork exposes "bounded KV unsupported" as a model
        // capability instead of a generate-time throw.
        if Self.isQwen4Model(modelName: prepared.request.modelName) {
            genParams.maxKVSize = nil
        }
        return genParams
    }

    /// Qwen4 carries two server-side incompatibilities with the batch tier:
    /// its `newCache` rejects a bounded KV cache (see above), and the
    /// BatchEngine's packed decode trips an assertion inside
    /// `Qwen4ExpAttention` (silently producing no tokens on a Release build).
    /// Both carve-outs exit when the fork's engine tier learns Qwen4's hybrid
    /// cache.
    static func isQwen4Model(modelName: String) -> Bool {
        modelName.lowercased().contains("qwen4")
    }

    private func tryCarriedSessionStream(
        prepared: PreparedBatchGeneration,
        genParams: GenerateParameters
    ) async -> AsyncThrowingStream<ModelRuntimeEvent, Error>? {
        let hasMedia = prepared.mlxMessages.contains { !$0.images.isEmpty || !$0.videos.isEmpty || !$0.audios.isEmpty }
        guard !hasMedia else { return nil }
        let generation = prepared.request.generation
        guard
            let sessionKey = SessionKeyResolver.resolve(
                explicit: generation.clientSessionId,
                user: generation.user,
                cacheHint: generation.cacheHint,
                policy: sessionKeyPolicy
            ) else { return nil }

        let cacheKey = SessionCache.key(modelName: prepared.request.modelName, sessionId: sessionKey)
        let laneAvailable = await carriedSessionLane.acquire(key: cacheKey)
        let decision = SessionReusePolicy.decide(
            sessionKey: sessionKey,
            hasMedia: false,
            draftStrategy: nil,
            thinkingBudgetTokens: nil,
            laneAvailable: laneAvailable
        )
        if case .reuse = decision {
            var carriedParams = genParams
            carriedParams.draftStrategy = nil
            let request = SessionStreamRequest(
                key: cacheKey,
                container: prepared.container,
                incoming: prepared.request.messages,
                parameters: carriedParams,
                additionalContext: prepared.thinkingContext,
                tools: makeToolTemplateSchemas(tools: prepared.request.tools, toolChoice: prepared.request.toolChoice)
            )
            if let sessionStream = await sessionCache.stream(request) {
                return streamSessionEvents(sessionStream, key: cacheKey)
            }
        }
        if laneAvailable {
            await carriedSessionLane.release(key: cacheKey)
        }
        return nil
    }

    private func generateDirect(_ inputs: DirectGenerationInputs) async throws
        -> AsyncThrowingStream<ModelRuntimeEvent, Error>
    {
        let drafterModel: (any MTPDrafterModel)?
        if inputs.mtpBlockSize != nil {
            let drafterContainer = try await loadMTPDrafter(
                modelPath: inputs.draftModelPath ?? inputs.modelPath,
                name: inputs.modelName,
                targetPath: inputs.modelPath
            )
            drafterModel = await drafterContainer.perform { UncheckedMTPDrafter(model: $0.model) }.model
        } else {
            drafterModel = nil
        }
        nonisolated(unsafe) let capturedDrafter = drafterModel
        nonisolated(unsafe) var directPromptTokens = 0
        let genStream: AsyncStream<Generation> = try await inputs.container.perform { context in
            let fullInput = MLXLMCommon.UserInput(
                chat: inputs.messages,
                processing: .init(),
                tools: inputs.toolsSpec,
                additionalContext: inputs.thinkingContext
            )
            let lmInput = try await context.processor.prepare(input: fullInput)
            directPromptTokens = lmInput.text.tokens.size
            try Self.validatePromptTokenCount(
                directPromptTokens,
                maxKVSize: inputs.genParams.maxKVSize,
                maxPromptTokens: maxPromptTokens
            )
            return try Self.executeDirectGeneration(
                context: context,
                lmInput: lmInput,
                inputs: inputs,
                drafter: capturedDrafter
            )
        }
        return Self.attributingPromptTokens(streamRuntimeEvents(from: genStream), promptTokens: directPromptTokens)
    }

    private static func executeDirectGeneration(
        context: ModelContext,
        lmInput: LMInput,
        inputs: DirectGenerationInputs,
        drafter: (any MTPDrafterModel)?
    ) throws -> AsyncStream<Generation> {
        var components = GenerationComponents()
        if let budget = inputs.thinkingBudgetTokens {
            guard let reasoning = context.configuration.reasoningConfig else {
                throw ThinkingBudgetError.unsupportedReasoningProtocol
            }
            components = try components.applyingThinkingBudget(
                ThinkingBudgetConfiguration(maximumTokenCount: budget),
                reasoning: reasoning,
                tokenizer: context.tokenizer
            )
        }
        if let drafter, let blockSize = inputs.mtpBlockSize {
            return try MLXLMCommon.generate(
                input: lmInput,
                parameters: inputs.genParams,
                context: context,
                mtpDrafter: drafter,
                blockSize: blockSize,
                components: components
            )
        }
        if inputs.genParams.draftStrategy?.usesBlockDiffusion == true {
            var specParams = inputs.genParams
            specParams.kvCache = nil
            specParams.maxKVSize = nil
            return try MLXLMCommon.generate(
                input: lmInput,
                cache: nil,
                state: nil,
                parameters: specParams,
                context: context,
                components: components,
                tools: inputs.toolSchemas
            )
        }
        return try MLXLMCommon.generate(
            input: lmInput,
            parameters: inputs.genParams,
            context: context,
            components: components,
            tools: inputs.toolSchemas
        )
    }
}
