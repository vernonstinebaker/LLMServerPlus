import Foundation
import MLX
import MLXLMCommon
import OSLog
import Testing
@testable import Inference

@Suite("MLXGenerationEngine Tests")
struct MLXGenerationEngineTests {
    private var hasMLXRuntime: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"
    }

    @Test("effective cache offset returns zero for empty cache")
    func emptyCacheOffset() {
        #expect(effectiveCacheOffset([]) == 0)
    }

    @Test("effective cache offset skips arrays cache")
    func hybridCacheOffset() {
        guard hasMLXRuntime else { return }

        let mamba = MambaCache()
        let kv = KVCacheSimple()
        kv.state = [MLX.zeros([1, 1, 4, 1]), MLX.zeros([1, 1, 4, 1])]
        #expect(effectiveCacheOffset([mamba, kv]) == 4)
    }

    @Test("two-phase prefill requires non-trimmable cache, gen prefix, and existing cache")
    func twoPhasePrefillDecision() {
        #expect(

            MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 12,
                stableTokenCount: 9,
                hasExistingCache: true
            )
        )

        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: false,
                promptTokenCount: 12,
                stableTokenCount: 9,
                hasExistingCache: true
            )
        )

        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 12,
                stableTokenCount: 12,
                hasExistingCache: true
            )
        )

        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 12,
                stableTokenCount: 9,
                hasExistingCache: false
            )
        )
    }

    @Test("inference signposter can create and end an interval without crashing")
    func signposterIntervalRoundtrip() {
        let id = signposter.makeSignpostID()
        let state = signposter.beginInterval("prefill", id: id)
        signposter.endInterval("prefill", state)
    }
}
