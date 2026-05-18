import MLXLMCommon
import Testing

struct VMLXCacheTests {
    @Test("CacheCoordinatorConfig applies default KV policy")
    func cacheCoordinatorConfigResolvesDefaultPolicy() {
        let config = CacheCoordinatorConfig(
            defaultKVMode: .turboQuant(keyBits: 3, valueBits: 2),
            defaultMaxKVSize: 4096,
            longPromptMultiplier: 1.5
        )

        let resolved = config.resolveKVPolicy(
            kvMode: .none,
            maxKVSize: nil,
            promptTokenCount: 7000
        )

        #expect(resolved.kvMode == .turboQuant(keyBits: 3, valueBits: 2))
        #expect(resolved.maxKVSize == 4096)
    }

    @Test("PagedCacheManager reports configured pool stats at init")
    func pagedCacheManagerInitialStats() {
        let manager = PagedCacheManager(blockSize: 32, maxBlocks: 8, modelKey: "test-model")

        #expect(manager.blockSize == 32)
        #expect(manager.maxBlocks == 8)
        #expect(manager.modelKey == "test-model")
        #expect(manager.stats.totalBlocks == 8)
        #expect(manager.stats.allocatedBlocks == 0)
        #expect(manager.stats.freeBlocks == 7)
    }

    @Test("CacheCoordinator wires paged cache from config")
    func cacheCoordinatorUsesConfiguredPagedCache() throws {
        let coordinator = CacheCoordinator(config: CacheCoordinatorConfig(
            usePagedCache: true,
            enableDiskCache: false,
            pagedBlockSize: 16,
            maxCacheBlocks: 9,
            modelKey: "cache-key"
        ))

        let pagedCache = try #require(coordinator.pagedCache)
        #expect(coordinator.diskCache == nil)
        #expect(pagedCache.blockSize == 16)
        #expect(pagedCache.maxBlocks == 9)
        #expect(pagedCache.modelKey == "cache-key")
    }
}
