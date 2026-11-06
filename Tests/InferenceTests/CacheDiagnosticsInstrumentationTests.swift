import Foundation
@testable import Inference
import LLMServerModels
import Testing

struct CacheDiagnosticsInstrumentationTests {
    @Test("stateless two-pass simulation reports prefix hit on second turn")
    func statelessTwoPassPrefixHit() async {
        let backend = MLXGenerationBackend(prefixCachePolicy: PrefixCachePolicy(maxPrefixCachesPerModel: 2))
        await backend._testSimulateCompletedGeneration(
            modelName: "bench-model",
            sessionId: "turn-1",
            cacheHint: "stable-prefix"
        )

        var stats = await backend.prefixCacheStats()
        #expect(stats.prefixCacheMisses == 1)
        #expect(stats.prefixCacheHits == 0)
        #expect(stats.availability == .authoritative)

        await backend._testRecordCacheLookup(
            modelName: "bench-model",
            sessionId: "turn-2",
            cacheHint: "stable-prefix"
        )
        stats = await backend.prefixCacheStats()
        #expect(stats.prefixCacheHits == 1)
    }

    @Test("a carried reused turn increments prefix cache hits")
    func carriedReuseIncrementsPrefixHits() async {
        let backend = MLXGenerationBackend(prefixCachePolicy: PrefixCachePolicy(maxPrefixCachesPerModel: 2))
        await backend._testRecordCarriedOutcome(reused: false)
        var stats = await backend.prefixCacheStats()
        #expect(stats.prefixCacheMisses == 1)
        #expect(stats.prefixCacheHits == 0)

        await backend._testRecordCarriedOutcome(reused: true)
        stats = await backend.prefixCacheStats()
        #expect(stats.prefixCacheHits == 1)
        #expect(stats.hits == 1)
        #expect(stats.availability == .authoritative)
    }

    @Test("prefix cache stats survive across turns until model invalidation")
    func statsSurviveUntilInvalidation() async throws {
        guard
            ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1",
            let modelPath = ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_MODEL_PATH"] else
        {
            return
        }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend(prefixCachePolicy: PrefixCachePolicy(maxPrefixCachesPerModel: 2))
        try await backend.preloadModel(at: modelPath, name: "cache-counter-model")

        await backend._testSimulateCompletedGeneration(
            modelName: "cache-counter-model",
            sessionId: "turn-1",
            cacheHint: "stable-prefix"
        )
        await backend._testRecordCacheLookup(
            modelName: "cache-counter-model",
            sessionId: "turn-2",
            cacheHint: "stable-prefix"
        )

        var stats = await backend.prefixCacheStats()
        #expect(stats.prefixCacheHits == 1)

        await backend.unloadModel(name: "cache-counter-model")
        stats = await backend.prefixCacheStats()
        #expect(stats.prefixCacheHits == 1)
        #expect(stats.invalidations >= 1)
    }
}
