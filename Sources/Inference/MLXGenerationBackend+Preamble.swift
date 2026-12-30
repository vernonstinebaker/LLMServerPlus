import Foundation
import LLMServerModels
@preconcurrency import MLXLMCommon

extension MLXGenerationBackend {
    static func effectiveThinkingBudgetTokens(
        modelName: String,
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?,
        maxTokens: Int,
        explicit: Int?
    ) -> Int? {
        if let explicit { return explicit }
        guard
            isQwen4Model(modelName: modelName), !tools.isEmpty, toolChoice != .some(.none),
            maxTokens >= 768 else { return nil }
        return min(512, maxTokens - 384)
    }

    static func makeGenerationComponents(
        thinkingBudgetTokens: Int?,
        isQwen4: Bool,
        container: ModelContainer
    ) async throws -> GenerationComponents {
        guard let budget = thinkingBudgetTokens else {
            return GenerationComponents()
        }
        return try await container.perform { context in
            guard let reasoning = context.configuration.reasoningConfig else {
                throw ThinkingBudgetError.unsupportedReasoningProtocol
            }
            let transition: ReasoningBudgetTransition? = (isQwen4 && reasoning.budgetTransition == nil)
                ? .immediate
                : nil
            return try GenerationComponents().applyingThinkingBudget(
                ThinkingBudgetConfiguration(
                    maximumTokenCount: budget,
                    transitionOverride: transition
                ),
                reasoning: reasoning,
                tokenizer: context.tokenizer
            )
        }
    }

    func tryCarriedSessionStream(
        prepared: PreparedBatchGeneration,
        genParams: GenerateParameters,
        components: GenerationComponents
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error>? {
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
                tools: makeToolTemplateSchemas(tools: prepared.request.tools, toolChoice: prepared.request.toolChoice),
                preambleKey: preambleKey(for: prepared.request, thinkingContext: prepared.thinkingContext),
                components: components
            )
            let gateToken: UUID
            do {
                gateToken = try await directGenerationGate.acquire()
            } catch {
                await carriedSessionLane.release(key: cacheKey)
                throw error
            }
            if let sessionStream = await sessionCache.stream(request) {
                return streamSessionEvents(sessionStream, key: cacheKey, gateToken: gateToken)
            }
            await directGenerationGate.release(token: gateToken)
        }
        if laneAvailable {
            await carriedSessionLane.release(key: cacheKey)
        }
        return nil
    }

    func preambleKey(
        for request: GenerationRequest,
        thinkingContext: [String: any Sendable]?
    ) -> PreambleCacheKey? {
        let split = PreambleCacheKey.splitLeadingSystem(request.messages)
        guard let instructions = split.instructions else { return nil }
        return PreambleCacheKey.make(
            modelName: request.modelName,
            instructions: instructions,
            tools: request.tools,
            toolChoice: request.toolChoice,
            additionalContext: thinkingContext
        )
    }

    static func prepareComponentsAndBudget(
        for prepared: PreparedBatchGeneration
    ) async throws -> (effectiveBudget: Int?, isQwen4: Bool, components: GenerationComponents) {
        let isQwen4 = isQwen4Model(modelName: prepared.request.modelName)
        let effectiveBudget = effectiveThinkingBudgetTokens(
            modelName: prepared.request.modelName,
            tools: prepared.request.tools,
            toolChoice: prepared.request.toolChoice,
            maxTokens: prepared.request.generation.maxTokens,
            explicit: prepared.request.generation.thinkingBudgetTokens
        )
        let components = try await makeGenerationComponents(
            thinkingBudgetTokens: effectiveBudget,
            isQwen4: isQwen4,
            container: prepared.container
        )
        return (effectiveBudget, isQwen4, components)
    }

    func tryPreambleCachedStream(
        prepared: PreparedBatchGeneration,
        genParams: GenerateParameters,
        mtpBlockSize: Int?,
        components: GenerationComponents
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error>? {
        let request = prepared.request
        guard
            PreambleCacheKey.isEligible(
                messages: request.messages,
                tools: request.tools,
                isQwen4: Self.isQwen4Model(modelName: request.modelName),
                thinkingBudgetTokens: request.generation.thinkingBudgetTokens,
                hasDraftStrategy: mtpBlockSize != nil || genParams.draftStrategy != nil
            ) else { return nil }

        let split = PreambleCacheKey.splitLeadingSystem(request.messages)
        guard let instructions = split.instructions, let last = split.remaining.last else { return nil }
        let key = PreambleCacheKey.make(
            modelName: request.modelName,
            instructions: instructions,
            tools: request.tools,
            toolChoice: request.toolChoice,
            additionalContext: prepared.thinkingContext
        )
        let toolSchemas = makeToolTemplateSchemas(tools: request.tools, toolChoice: request.toolChoice)
        let historyMessages = mapOpenAIChatToMLX(Array(split.remaining.dropLast()))
        let lastMessage = mapOpenAIChatToMLX([last])
        var params = genParams
        params.draftStrategy = nil
        let anchorRequest = PreambleAnchorRequest(
            key: key,
            container: prepared.container,
            instructions: instructions,
            parameters: params,
            additionalContext: prepared.thinkingContext,
            tools: toolSchemas
        )
        let gateToken = try await directGenerationGate.acquire()
        let forked = await preambleCache.forkSession(
            PreambleForkRequest(
                key: key,
                history: historyMessages,
                parameters: params,
                additionalContext: prepared.thinkingContext,
                tools: toolSchemas,
                components: components
            )
        )
        let session = forked ?? SendableChatSession(
            value: ChatSession(
                prepared.container,
                instructions: instructions,
                history: historyMessages,
                generateParameters: params,
                components: components,
                additionalContext: prepared.thinkingContext,
                tools: toolSchemas
            )
        )
        return streamPreambleSessionEvents(
            session.value.streamDetails(to: lastMessage),
            session: session,
            anchorRequest: anchorRequest,
            wasHit: forked != nil,
            gateToken: gateToken
        )
    }
}
