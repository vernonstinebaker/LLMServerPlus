import Foundation

public struct PrefixCachePolicy: Sendable, Equatable, Codable {
    public let maxPrefixCachesPerModel: Int
    public let maxPrefixKeyTokens: Int
    public let enableDiskCache: Bool
    public let diskCacheDirectory: String?
    public let diskCacheMaxGB: Float

    public init(
        maxPrefixCachesPerModel: Int = 2,
        maxPrefixKeyTokens: Int = 512,
        enableDiskCache: Bool = false,
        diskCacheDirectory: String? = nil,
        diskCacheMaxGB: Float = 10
    ) {
        self.maxPrefixCachesPerModel = max(1, maxPrefixCachesPerModel)
        self.maxPrefixKeyTokens = max(0, maxPrefixKeyTokens)
        self.enableDiskCache = enableDiskCache
        self.diskCacheDirectory = diskCacheDirectory
        self.diskCacheMaxGB = max(0.1, diskCacheMaxGB)
    }

    public init(config: ServerConfig) {
        self.init(
            maxPrefixCachesPerModel: config.maxPrefixCachesPerModel,
            maxPrefixKeyTokens: config.maxPrefixKeyTokens,
            enableDiskCache: config.enableDiskCache,
            diskCacheDirectory: config.diskCacheDirectory,
            diskCacheMaxGB: config.diskCacheMaxGB
        )
    }

    public func resolvedDiskCacheDirectoryURL(
        configRoot: String = ServerConfig.configDirectory
    ) throws -> URL? {
        guard enableDiskCache else { return nil }
        let path = diskCacheDirectory ?? ServerConfig.defaultDiskCacheDirectory
        return try DiskCacheDirectoryValidator.validatedURL(path: path, withinRoot: configRoot)
    }
}
