@testable import Inference
import LLMServerModels
import MLXLMCommon
import Testing

struct PrefixCachePolicyPlumbingTests {
    @Test("MLXService stores configured prefix cache policy")
    func mlxServiceStoresPolicy() {
        let policy = PrefixCachePolicy(maxPrefixCachesPerModel: 3, maxPrefixKeyTokens: 1024)
        let service = MLXService(modelsDirectory: "/tmp", prefixCachePolicy: policy)
        #expect(service._testPrefixCachePolicy() == policy)
    }

    @Test("MLXGenerationBackend stores configured prefix cache policy")
    func backendStoresPolicy() async {
        let policy = PrefixCachePolicy(maxPrefixCachesPerModel: 3, maxPrefixKeyTokens: 1024)
        let backend = MLXGenerationBackend(prefixCachePolicy: policy)
        #expect(await backend._testPrefixCachePolicy() == policy)
    }

    @Test("PrefixCachePolicy maps retention to CacheCoordinatorConfig.maxCacheBlocks")
    func policyMapsRetentionToCoordinatorConfig() throws {
        let policy = PrefixCachePolicy(maxPrefixCachesPerModel: 3, maxPrefixKeyTokens: 1024)
        let config = try policy.makeCacheCoordinatorConfig(modelKey: "fixture-model")
        #expect(config.usePagedCache == true)
        #expect(config.enableDiskCache == false)
        #expect(config.maxCacheBlocks == 3)
        #expect(config.modelKey == "fixture-model")
        #expect(config.diskCacheDir == nil)
    }

    @Test("PrefixCachePolicy wires disk cache tier when enabled")
    func policyWiresDiskCacheTier() throws {
        let policy = PrefixCachePolicy(
            maxPrefixCachesPerModel: 2,
            enableDiskCache: true,
            diskCacheDirectory: ServerConfig.defaultDiskCacheDirectory,
            diskCacheMaxGB: 4
        )
        let config = try policy.makeCacheCoordinatorConfig(modelKey: "disk-model")
        #expect(config.enableDiskCache == true)
        #expect(config.diskCacheMaxGB == 4)
        #expect(config.diskCacheDir != nil)

        let coordinator = CacheCoordinator(config: config)
        #expect(coordinator.diskCache != nil)
        #expect(coordinator.pagedCache != nil)
    }

    @Test("CacheCoordinator reflects configured retention on model load")
    func coordinatorReflectsRetentionOnLoad() throws {
        let policy = PrefixCachePolicy(maxPrefixCachesPerModel: 5, maxPrefixKeyTokens: 256)
        let coordinator = try CacheCoordinator(config: policy.makeCacheCoordinatorConfig(modelKey: "wired-model"))
        let pagedCache = try #require(coordinator.pagedCache)
        #expect(pagedCache.maxBlocks == 5)
        #expect(pagedCache.modelKey == "wired-model")
    }

    @Test("prefixCacheStats exposes disk tier counters when disk cache is enabled")
    func prefixCacheStatsIncludesDiskTierCounters() async {
        let policy = PrefixCachePolicy(
            enableDiskCache: true,
            diskCacheDirectory: ServerConfig.defaultDiskCacheDirectory
        )
        let backend = MLXGenerationBackend(prefixCachePolicy: policy)
        let stats = await backend.prefixCacheStats()
        #expect(stats.availability == .authoritative)
        #expect(stats.sessionCacheHits == 0)
        #expect(stats.sessionCacheMisses == 0)
    }
}
