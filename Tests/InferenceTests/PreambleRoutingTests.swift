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

    @Test("routing eligibility separates Qwen4 and tool requests from plain non-Qwen4 and draft requests")
    func routingEligibilityMatrix() {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "search"))
        let systemUser: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("You are helpful.")),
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
        #expect(!PreambleCacheKey.isEligible(
            messages: systemUser,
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
        #expect(!PreambleCacheKey.isEligible(
            messages: systemUser,
            tools: [tool],
            isQwen4: true,
            thinkingBudgetTokens: 256,
            hasDraftStrategy: false
        ))
    }
}
