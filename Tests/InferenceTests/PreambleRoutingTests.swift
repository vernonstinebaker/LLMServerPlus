import Foundation
@testable import Inference
import LLMServerModels
import Testing

struct PreambleRoutingTests {
    @Test("unloadModel clears preamble anchors for the unloaded model only")
    func unloadModelClearsMatchingPreambleAnchors() async {
        let backend = MLXGenerationBackend(
            maxCachedModels: 2,
            prefixCachePolicy: PrefixCachePolicy(maxPrefixCachesPerModel: 4)
        )
        await backend._testInsertPreambleAnchor(modelName: "qwen4", digest: "a")
        await backend._testInsertPreambleAnchor(modelName: "qwen3.8", digest: "b")
        #expect(await backend._testPreambleCacheCount() == 2)

        await backend.unloadModel(name: "qwen4")
        #expect(await backend._testPreambleCacheCount() == 1)

        _ = await backend.unloadAllModels()
        #expect(await backend._testPreambleCacheCount() == 0)
    }

    @Test("routing eligibility allows plain, Qwen4, developer, and tool requests; rejects draft and missing system")
    func routingEligibilityMatrix() {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "search"))
        let systemUser: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("You are helpful.")),
            .init(role: "user", content: .text("Hello"))
        ]
        let developerUser: [OpenAIModels.ChatMessage] = [
            .init(role: "developer", content: .text("You are helpful.")),
            .init(role: "user", content: .text("Hello"))
        ]
        let noSystem: [OpenAIModels.ChatMessage] = [
            .init(role: "user", content: .text("Hello"))
        ]
        #expect(PreambleCacheKey.isEligible(
            messages: systemUser,
            tools: [],
            isQwen4: true,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
        #expect(PreambleCacheKey.isEligible(
            messages: systemUser,
            tools: [tool],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
        #expect(PreambleCacheKey.isEligible(
            messages: systemUser,
            tools: [],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
        #expect(PreambleCacheKey.isEligible(
            messages: developerUser,
            tools: [],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
        #expect(!PreambleCacheKey.isEligible(
            messages: noSystem,
            tools: [],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
        #expect(!PreambleCacheKey.isEligible(
            messages: systemUser,
            tools: [tool],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: true
        ))
        #expect(PreambleCacheKey.isEligible(
            messages: systemUser,
            tools: [tool],
            isQwen4: true,
            thinkingBudgetTokens: 256,
            hasDraftStrategy: false
        ))
    }

    @Test("carried session draft filtering allows MTP while bypassing non-MTP mapped strategies")
    func carriedSessionDraftFiltering() {
        #expect(MLXGenerationBackend.effectiveCarriedDraftStrategy(
            requestStrategy: nil, mappedStrategy: nil
        ) == nil)
        #expect(MLXGenerationBackend.effectiveCarriedDraftStrategy(
            requestStrategy: .mtp(blockSize: 4), mappedStrategy: nil
        ) == nil)
        #expect(MLXGenerationBackend.effectiveCarriedDraftStrategy(
            requestStrategy: .autoregressive(numDraftTokens: 2), mappedStrategy: nil
        ) == nil)
        #expect(MLXGenerationBackend.effectiveCarriedDraftStrategy(
            requestStrategy: .dflash(blockSize: 4),
            mappedStrategy: .dflash(drafterPath: URL(fileURLWithPath: "/tmp/d"), blockSize: 4)
        ) == .dflash(blockSize: 4))
    }

    @Test("SessionCache reuses entries only when speculative block sizes match and resolves start outcome explicitly")
    func sessionCacheSpeculativeReuseAndOutcome() {
        #expect(SessionCache.shouldReuseEntry(existingBlockSize: nil, requestedBlockSize: nil))
        #expect(SessionCache.shouldReuseEntry(existingBlockSize: 4, requestedBlockSize: 4))
        #expect(!SessionCache.shouldReuseEntry(existingBlockSize: 4, requestedBlockSize: nil))
        #expect(!SessionCache.shouldReuseEntry(existingBlockSize: nil, requestedBlockSize: 4))
        #expect(!SessionCache.shouldReuseEntry(existingBlockSize: 4, requestedBlockSize: 8))

        #expect(SessionCache.resolveStartOutcome(didDiverge: true, hasForkedSession: false) == "diverged")
        #expect(SessionCache.resolveStartOutcome(didDiverge: true, hasForkedSession: true) == "diverged")
        #expect(SessionCache.resolveStartOutcome(didDiverge: false, hasForkedSession: true) == "preamble-reuse")
        #expect(SessionCache.resolveStartOutcome(didDiverge: false, hasForkedSession: false) == "new")
    }

    @Test("explicit request-level MTP stays eligible for SessionCache/PreambleCache while other drafts go direct")
    func explicitDraftDirectRouting() {
        #expect(!MLXGenerationBackend.routesExplicitDraftDirectly(
            .init(temperature: 0, maxTokens: 64, draftStrategy: nil, draftStrategyFromProfile: false)
        ))
        #expect(!MLXGenerationBackend.routesExplicitDraftDirectly(
            .init(temperature: 0, maxTokens: 64, draftStrategy: .mtp(blockSize: 4), draftStrategyFromProfile: false)
        ))
        #expect(!MLXGenerationBackend.routesExplicitDraftDirectly(
            .init(temperature: 0, maxTokens: 64, draftStrategy: .dflash(blockSize: 4), draftStrategyFromProfile: true)
        ))
        #expect(MLXGenerationBackend.routesExplicitDraftDirectly(
            .init(temperature: 0, maxTokens: 64, draftStrategy: .dflash(blockSize: 4), draftStrategyFromProfile: false)
        ))
        #expect(MLXGenerationBackend.routesExplicitDraftDirectly(
            .init(
                temperature: 0,
                maxTokens: 64,
                draftStrategy: .ddtree(branchingBudget: 16, blockSize: 4),
                draftStrategyFromProfile: false
            )
        ))
    }

    @Test("preamble reuse telemetry requires both a fork hit and cached prompt tokens")
    func preambleReuseTelemetryRequiresCachedTokens() {
        #expect(MLXGenerationBackend.effectivePreambleReuse(wasForkHit: true, cachedPromptTokens: 1024))
        #expect(!MLXGenerationBackend.effectivePreambleReuse(wasForkHit: true, cachedPromptTokens: 0))
        #expect(!MLXGenerationBackend.effectivePreambleReuse(wasForkHit: false, cachedPromptTokens: 1024))
        #expect(!MLXGenerationBackend.effectivePreambleReuse(wasForkHit: false, cachedPromptTokens: 0))
    }
}
