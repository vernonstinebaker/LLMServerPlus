import Foundation
@testable import Inference
import MLX
import Testing

@Suite(.serialized)
struct VMLXCacheCoordinatorIntegrationTests {
    private var runtimeTestsEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"
    }

    private var testModelPath: String? {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_MODEL_PATH"]
    }

    @Test("model load enables caching through vmlx coordinator", .timeLimit(.minutes(1)))
    func modelLoadEnablesCachingThroughCoordinator() async throws {
        guard runtimeTestsEnabled, let modelPath = testModelPath else {
            return
        }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend()
        try await backend.preloadModel(at: modelPath, name: "cache-test-model")

        let coordinator = await backend._testCacheCoordinator(for: "cache-test-model")
        let loadedModels = await backend._testCachedModelNames()

        #expect(loadedModels.contains("cache-test-model"))
        #expect(coordinator != nil)
        #expect(coordinator?.pagedCache != nil)
    }

    @Test("unload clears coordinator-backed cache state", .timeLimit(.minutes(1)))
    func unloadClearsCoordinatorBackedCacheState() async throws {
        guard runtimeTestsEnabled, let modelPath = testModelPath else {
            return
        }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend()
        try await backend.preloadModel(at: modelPath, name: "cache-unload-model")

        let coordinator = try #require(await backend._testCacheCoordinator(for: "cache-unload-model"))
        _ = coordinator.fetch(tokens: [1, 2, 3, 4])
        #expect(coordinator.pagedCache?.stats.cacheMisses == 1)

        await backend.unloadModel(name: "cache-unload-model")

        let loadedModels = await backend._testCachedModelNames()
        #expect(!loadedModels.contains("cache-unload-model"))
        #expect(coordinator.pagedCache?.stats.cacheMisses == 0)
        #expect(await backend._testCacheInvalidationCount() == 1)
    }

    @Test("idle eviction clears coordinator-backed cache state", .timeLimit(.minutes(1)))
    func idleEvictionClearsCoordinatorBackedCacheState() async throws {
        guard runtimeTestsEnabled, let modelPath = testModelPath else {
            return
        }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend(idleTimeoutSeconds: 1)
        try await backend.preloadModel(at: modelPath, name: "cache-idle-model")

        let coordinator = try #require(await backend._testCacheCoordinator(for: "cache-idle-model"))
        _ = coordinator.fetch(tokens: [11, 12, 13, 14])
        #expect(coordinator.pagedCache?.stats.cacheMisses == 1)

        try await Task.sleep(for: .seconds(2))

        let loadedModels = await backend._testCachedModelNames()
        #expect(!loadedModels.contains("cache-idle-model"))
        #expect(coordinator.pagedCache?.stats.cacheMisses == 0)
        #expect(await backend._testCacheInvalidationCount() == 1)
    }

    @Test("prefixCacheStats() reflects live coordinator tier counters", .timeLimit(.minutes(1)))
    func prefixCacheStatsReflectLiveCoordinatorTierCounters() async throws {
        guard runtimeTestsEnabled, let modelPath = testModelPath else {
            return
        }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend()
        try await backend.preloadModel(at: modelPath, name: "cache-stats-model")

        let coordinator = try #require(await backend._testCacheCoordinator(for: "cache-stats-model"))
        _ = coordinator.fetch(tokens: [21, 22, 23, 24])

        let stats = await backend.prefixCacheStats()
        #expect(stats.hits == 0)
        #expect(stats.misses == 1)
        #expect(stats.warmups == 0)
        #expect(stats.invalidations == 0)
        #expect(stats.sessionCacheHits == 0)
        #expect(stats.sessionCacheMisses == 0)
        #expect(stats.prefixCacheHits == 0)
        #expect(stats.prefixCacheMisses == 1)
    }
}
