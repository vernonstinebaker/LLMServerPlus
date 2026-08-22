import Foundation
import LLMServerModels
import Testing

struct GenerationRuntimeStatsTests {
    @Test("missing keys decode as nil")
    func missingKeysDecodeAsNil() throws {
        let stats = try JSONCoding.decode(GenerationRuntimeStats.self, from: Data("{}".utf8))
        #expect(stats.decodeTokensPerSecond == nil)
        #expect(stats.promptTokensPerSecond == nil)
        #expect(stats.generateTimeSeconds == nil)
        #expect(stats.promptTimeSeconds == nil)
        #expect(stats.proposedDraftTokens == nil)
        #expect(stats.acceptedDraftTokens == nil)
        #expect(stats.acceptanceRate == nil)
        #expect(stats.meanAcceptedPerRound == nil)
        #expect(stats.roundCount == nil)
        #expect(stats.blockSize == nil)
    }

    @Test("generation runtime stats round-trip through Codable")
    func roundTrip() throws {
        let stats = GenerationRuntimeStats(
            decodeTokensPerSecond: 42.5,
            promptTokensPerSecond: 900,
            generateTimeSeconds: 1.25,
            promptTimeSeconds: 0.2,
            proposedDraftTokens: 32,
            acceptedDraftTokens: 24,
            acceptanceRate: 0.75,
            meanAcceptedPerRound: 3,
            roundCount: 8,
            blockSize: 4
        )
        let decoded = try JSONCoding.decode(GenerationRuntimeStats.self, from: JSONCoding.encode(stats))
        #expect(decoded == stats)
    }

    @Test("withBlockSize fills a missing block size without clobbering an existing one")
    func withBlockSizePrefersExisting() {
        let empty = GenerationRuntimeStats(decodeTokensPerSecond: 10)
        #expect(empty.withBlockSize(4).blockSize == 4)
        let set = GenerationRuntimeStats(decodeTokensPerSecond: 10, blockSize: 8)
        #expect(set.withBlockSize(4).blockSize == 8)
        #expect(set.withBlockSize(nil).blockSize == 8)
    }
}
