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
}
