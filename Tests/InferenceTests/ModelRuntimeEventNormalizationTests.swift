import Foundation
@testable import Inference
import LLMServerModels
import Testing

struct ModelRuntimeEventNormalizationTests {
    @Test("tokens maps to content when non-empty")
    func tokensToContent() {
        let event = ModelRuntimeEvent.tokens("hello")
        #expect(event.normalized == .content("hello"))
    }

    @Test("empty tokens maps to nil")
    func emptyTokensToNil() {
        let event = ModelRuntimeEvent.tokens("")
        #expect(event.normalized == nil)
    }

    @Test("reasoning maps to reasoning")
    func reasoningToReasoning() {
        let event = ModelRuntimeEvent.reasoning("because")
        #expect(event.normalized == .reasoning("because"))
    }

    @Test("empty reasoning maps to reasoning with empty string")
    func emptyReasoningMapsToReasoning() {
        let event = ModelRuntimeEvent.reasoning("")
        #expect(event.normalized == .reasoning(""))
    }

    @Test("toolInvocation maps to toolInvocation")
    func toolInvocationMapping() {
        let event = ModelRuntimeEvent.toolInvocation(name: "lookup", argsJSON: #"{"q":"x"}"#)
        #expect(event.normalized == .toolInvocation(name: "lookup", argsJSON: #"{"q":"x"}"#))
    }

    @Test("usage case normalized returns .usage")
    func usageNormalizesToUsage() {
        let event = ModelRuntimeEvent.usage(promptTokens: 10, completionTokens: 5)
        #expect(event.normalized == .usage(promptTokens: 10, completionTokens: 5))
    }

    @Test("scheduling case normalized returns nil")
    func schedulingNormalizesToNil() {
        let event = ModelRuntimeEvent.scheduling(queueWaitMs: 12.5)
        #expect(event.normalized == nil)
    }

    @Test("usage case with cachedTokens propagates cachedTokens through normalized")
    func usageNormalizationPropagatesCachedTokens() {
        let event = ModelRuntimeEvent.usage(promptTokens: 10, completionTokens: 5, cachedTokens: 4)
        #expect(event.normalized == .usage(promptTokens: 10, completionTokens: 5, cachedTokens: 4))
    }

    @Test("finish case normalized returns .finish")
    func finishNormalizesToFinish() {
        let event = ModelRuntimeEvent.finish(reason: "length")
        #expect(event.normalized == .finish(reason: "length"))
    }

    @Test("MLXGenerationBackend.finishReason maps stopReason values")
    func finishReasonMapping() {
        #expect(MLXGenerationBackend.finishReason(from: .length) == "length")
        #expect(MLXGenerationBackend.finishReason(from: .stop) == "stop")
        #expect(MLXGenerationBackend.finishReason(from: .cancelled) == "stop")
        #expect(MLXGenerationBackend.finishReason(from: .steered) == "stop")
        #expect(MLXGenerationBackend.finishReason(from: .interrupted) == "stop")
    }

    @Test("generationStats case normalized returns nil")
    func generationStatsNormalizesToNil() {
        let event = ModelRuntimeEvent.generationStats(
            GenerationRuntimeStats(decodeTokensPerSecond: 12, acceptedDraftTokens: 3)
        )
        #expect(event.normalized == nil)
    }
}
