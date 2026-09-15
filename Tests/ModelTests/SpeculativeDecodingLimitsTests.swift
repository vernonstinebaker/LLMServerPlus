import LLMServerModels
import Testing

struct SpeculativeDecodingLimitsTests {
    @Test("speculativeBlockSize clamp keeps values inside 1...16")
    func speculativeBlockSizeClamp() {
        #expect(SpeculativeDecodingLimits.minBlockSize == 1)
        #expect(SpeculativeDecodingLimits.maxBlockSize == 16)
        #expect(SpeculativeDecodingLimits.defaultBlockSize == 4)
        #expect(SpeculativeDecodingLimits.clampBlockSize(4) == 4)
        #expect(SpeculativeDecodingLimits.clampBlockSize(1) == 1)
        #expect(SpeculativeDecodingLimits.clampBlockSize(8) == 8)
        #expect(SpeculativeDecodingLimits.clampBlockSize(16) == 16)
        #expect(SpeculativeDecodingLimits.clampBlockSize(0) == 1)
        #expect(SpeculativeDecodingLimits.clampBlockSize(-3) == 1)
        #expect(SpeculativeDecodingLimits.clampBlockSize(17) == 16)
        #expect(SpeculativeDecodingLimits.clampBlockSize(64) == 16)
    }
}
