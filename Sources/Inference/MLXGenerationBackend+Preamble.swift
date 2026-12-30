import Foundation
import LLMServerModels
@preconcurrency import MLXLMCommon

extension MLXGenerationBackend {
    func tryCarriedSessionStream(
        prepared: PreparedBatchGeneration,
        genParams: GenerateParameters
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
                preambleKey: preambleKey(for: prepared.request, thinkingContext: prepared.thinkingContext)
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

    func tryPreambleCachedStream(
        request: GenerationRequest,
        container: ModelContainer,
        genParams: GenerateParameters,
        thinkingContext: [String: any Sendable]?,
        mtpBlockSize: Int?
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error>? {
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
            additionalContext: thinkingContext
        )
        let toolSchemas = makeToolTemplateSchemas(tools: request.tools, toolChoice: request.toolChoice)
        let historyMessages = mapOpenAIChatToMLX(Array(split.remaining.dropLast()))
        let lastMessage = mapOpenAIChatToMLX([last])
        var params = genParams
        params.draftStrategy = nil
        let anchorRequest = PreambleAnchorRequest(
            key: key,
            container: container,
            instructions: instructions,
            parameters: params,
            additionalContext: thinkingContext,
            tools: toolSchemas
        )
        let gateToken = try await directGenerationGate.acquire()
        let forked = await preambleCache.forkSession(
            PreambleForkRequest(
                key: key,
                history: historyMessages,
                parameters: params,
                additionalContext: thinkingContext,
                tools: toolSchemas
            )
        )
        let session = forked ?? SendableChatSession(
            value: ChatSession(
                container,
                instructions: instructions,
                history: historyMessages,
                generateParameters: params,
                additionalContext: thinkingContext,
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
