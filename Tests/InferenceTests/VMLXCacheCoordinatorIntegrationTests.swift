import Foundation
@testable import Inference
import LLMServerModels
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

        let backend = MLXGenerationBackend(prefixCachePolicy: PrefixCachePolicy(maxPrefixCachesPerModel: 4))
        try await backend.preloadModel(at: modelPath, name: "cache-test-model")

        let coordinator = await backend._testCacheCoordinator(for: "cache-test-model")
        let loadedModels = await backend._testCachedModelNames()

        #expect(loadedModels.contains("cache-test-model"))
        #expect(coordinator != nil)
        #expect(coordinator?.pagedCache != nil)
        #expect(coordinator?.pagedCache?.maxBlocks == 4)
    }

    /// The per-test budget includes waiting on the global serialized-MLX
    /// lock; under full-suite parallelism that queue can exceed five minutes.
    @Test("unload clears coordinator-backed cache state", .timeLimit(.minutes(10)))
    func unloadClearsCoordinatorBackedCacheState() async throws {
        guard runtimeTestsEnabled, let modelPath = testModelPath else {
            return
        }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend()
        try await backend.preloadModel(at: modelPath, name: "cache-unload-model")

        let coordinator = try #require(await backend._testCacheCoordinator(for: "cache-unload-model"))
        #expect(coordinator.pagedCache != nil)

        await backend.unloadModel(name: "cache-unload-model")

        let loadedModels = await backend._testCachedModelNames()
        #expect(!loadedModels.contains("cache-unload-model"))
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
        #expect(coordinator.pagedCache != nil)

        try await Task.sleep(for: .seconds(2))

        let loadedModels = await backend._testCachedModelNames()
        #expect(!loadedModels.contains("cache-idle-model"))
        #expect(await backend._testCacheInvalidationCount() == 1)
    }

    @Test("prefixCacheStats() reflects the live coordinator", .timeLimit(.minutes(1)))
    func prefixCacheStatsReflectLiveCoordinator() async throws {
        guard runtimeTestsEnabled, let modelPath = testModelPath else {
            return
        }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend()
        try await backend.preloadModel(at: modelPath, name: "cache-stats-model")

        let coordinator = try #require(await backend._testCacheCoordinator(for: "cache-stats-model"))
        #expect(coordinator.pagedCache != nil)

        let stats = await backend.prefixCacheStats()
        #expect(stats.hits == 0)
        #expect(stats.misses == 0)
        #expect(stats.warmups == 0)
        #expect(stats.invalidations == 0)
        #expect(stats.sessionCacheHits == 0)
        #expect(stats.sessionCacheMisses == 0)
        #expect(stats.prefixCacheHits == 0)
        #expect(stats.prefixCacheMisses == 0)
        #expect(stats.availability == .authoritative)
    }

    @Test("model load enables disk cache tier when configured", .timeLimit(.minutes(1)))
    func modelLoadEnablesDiskCacheTierWhenConfigured() async throws {
        guard runtimeTestsEnabled, let modelPath = testModelPath else {
            return
        }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let policy = PrefixCachePolicy(
            maxPrefixCachesPerModel: 4,
            enableDiskCache: true,
            diskCacheDirectory: ServerConfig.defaultDiskCacheDirectory,
            diskCacheMaxGB: 1
        )
        let backend = MLXGenerationBackend(prefixCachePolicy: policy)
        try await backend.preloadModel(at: modelPath, name: "disk-cache-model")

        let coordinator = try #require(await backend._testCacheCoordinator(for: "disk-cache-model"))
        #expect(coordinator.pagedCache != nil)
        #expect(coordinator.diskCache != nil)
        #expect(coordinator.config.enableDiskCache == true)
        #expect(coordinator.config.diskCacheDir != nil)
    }
}
