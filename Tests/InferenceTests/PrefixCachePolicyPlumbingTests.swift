@testable import Inference
import LLMServerModels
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
