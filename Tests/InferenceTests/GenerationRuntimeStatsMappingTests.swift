import Foundation
@testable import Inference
import LLMServerModels
import MLXLMCommon
import Testing

struct GenerationRuntimeStatsMappingTests {
    @Test("maps vMLX completion info and speculative telemetry")
    func mapsCompletionInfo() {
        let telemetry = SpeculativeDecodingTelemetry(
            roundCount: 4,
            draftTokenCount: 16,
            acceptedDraftTokenCount: 12
        )
        let info = GenerateCompletionInfo(
            promptTokenCount: 20,
            cachedPromptTokenCount: 7,
            generationTokenCount: 40,
            evictedTokenCount: 3,
            reasoningTokenCount: 2,
            answerTokenCount: 1,
            promptTime: 0.5,
            generationTime: 2.0,
            proposedDraftTokens: 16,
            acceptedDraftTokens: 12,
            speculativeDecodingTelemetry: telemetry
        )
        let stats = GenerationRuntimeStats(info: info, blockSize: 4)
        #expect(stats.decodeTokensPerSecond == 20)
        #expect(stats.promptTokensPerSecond == 40)
        #expect(stats.generateTimeSeconds == 2.0)
        #expect(stats.promptTimeSeconds == 0.5)
        #expect(stats.proposedDraftTokens == 16)
        #expect(stats.acceptedDraftTokens == 12)
        #expect(stats.acceptanceRate == 0.75)
        #expect(stats.meanAcceptedPerRound == 3)
        #expect(stats.roundCount == 4)
        #expect(stats.blockSize == 4)
        #expect(stats.cachedPromptTokens == 7)
        #expect(stats.evictedTokens == 3)
        #expect(stats.reasoningTokens == 2)
        #expect(stats.answerTokens == 1)
    }

    @Test("zero generate time omits decode tokens per second")
    func zeroGenerateTimeOmitsDecodeRate() {
        let info = GenerateCompletionInfo(
            promptTokenCount: 10,
            generationTokenCount: 5,
            promptTime: 0,
            generationTime: 0
        )
        let stats = GenerationRuntimeStats(info: info)
        #expect(stats.decodeTokensPerSecond == nil)
        #expect(stats.promptTokensPerSecond == nil)
        #expect(stats.acceptanceRate == nil)
        #expect(stats.roundCount == nil)
    }

    @Test("usage reports total prompt tokens and the reused prefix")
    func usageReportsCachedPromptTokens() {
        let info = GenerateCompletionInfo(
            promptTokenCount: 20,
            cachedPromptTokenCount: 7,
            generationTokenCount: 40,
            promptTime: 0.5,
            generationTime: 2.0
        )
        let usage = MLXGenerationBackend.usageCounts(from: info)
        #expect(usage.promptTokens == 27)
        #expect(usage.completionTokens == 40)
        #expect(usage.cachedTokens == 7)
    }
}
