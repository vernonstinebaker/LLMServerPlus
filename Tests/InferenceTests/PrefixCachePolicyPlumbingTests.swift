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
    func policyMapsRetentionToCoordinatorConfig() {
        let policy = PrefixCachePolicy(maxPrefixCachesPerModel: 3, maxPrefixKeyTokens: 1024)
        let config = policy.makeCacheCoordinatorConfig(modelKey: "fixture-model")
        #expect(config.usePagedCache == true)
        #expect(config.enableDiskCache == false)
        #expect(config.maxCacheBlocks == 3)
        #expect(config.modelKey == "fixture-model")
    }

    @Test("CacheCoordinator reflects configured retention on model load")
    func coordinatorReflectsRetentionOnLoad() throws {
        let policy = PrefixCachePolicy(maxPrefixCachesPerModel: 5, maxPrefixKeyTokens: 256)
        let coordinator = CacheCoordinator(config: policy.makeCacheCoordinatorConfig(modelKey: "wired-model"))
        let pagedCache = try #require(coordinator.pagedCache)
        #expect(pagedCache.maxBlocks == 5)
        #expect(pagedCache.modelKey == "wired-model")
    }
}
