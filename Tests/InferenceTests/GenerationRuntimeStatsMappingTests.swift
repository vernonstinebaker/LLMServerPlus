import Foundation
@testable import Inference
import LLMServerModels
import MLXLMCommon
import Testing

struct GenerationRuntimeStatsMappingTests {
    @Test("maps vMLX completion info without unavailable speculative telemetry")
    func mapsCompletionInfo() {
        let info = GenerateCompletionInfo(
            promptTokenCount: 20,
            generationTokenCount: 40,
            promptTime: 0.5,
            generationTime: 2.0
        )
        let stats = GenerationRuntimeStats(info: info, blockSize: 4)
        #expect(stats.decodeTokensPerSecond == 20)
        #expect(stats.promptTokensPerSecond == 40)
        #expect(stats.generateTimeSeconds == 2.0)
        #expect(stats.promptTimeSeconds == 0.5)
        #expect(stats.proposedDraftTokens == nil)
        #expect(stats.acceptedDraftTokens == nil)
        #expect(stats.acceptanceRate == nil)
        #expect(stats.meanAcceptedPerRound == nil)
        #expect(stats.roundCount == nil)
        #expect(stats.blockSize == 4)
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
}
