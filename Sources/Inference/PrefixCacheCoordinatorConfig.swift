import Foundation
import LLMServerModels
import MLXLMCommon

extension PrefixCachePolicy {
    func makeCacheCoordinatorConfig(modelKey: String) throws -> CacheCoordinatorConfig {
        var diskCacheDir: URL?
        if enableDiskCache, let url = try resolvedDiskCacheDirectoryURL() {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            diskCacheDir = url
        }
        return CacheCoordinatorConfig(
            usePagedCache: true,
            enableDiskCache: enableDiskCache,
            pagedBlockSize: 64,
            maxCacheBlocks: maxPrefixCachesPerModel,
            diskCacheMaxGB: diskCacheMaxGB,
            diskCacheDir: diskCacheDir,
            modelKey: modelKey
        )
    }
}
