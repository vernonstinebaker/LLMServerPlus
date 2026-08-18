import LLMServerModels
import MLXLMCommon

extension PrefixCachePolicy {
    func makeCacheCoordinatorConfig(modelKey: String) -> CacheCoordinatorConfig {
        CacheCoordinatorConfig(
            usePagedCache: true,
            enableDiskCache: false,
            pagedBlockSize: 64,
            maxCacheBlocks: maxPrefixCachesPerModel,
            modelKey: modelKey
        )
    }
}
