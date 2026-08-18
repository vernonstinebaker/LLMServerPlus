public struct PrefixCachePolicy: Sendable, Equatable, Codable {
    public let maxPrefixCachesPerModel: Int
    public let maxPrefixKeyTokens: Int

    public init(maxPrefixCachesPerModel: Int = 2, maxPrefixKeyTokens: Int = 512) {
        self.maxPrefixCachesPerModel = max(1, maxPrefixCachesPerModel)
        self.maxPrefixKeyTokens = max(0, maxPrefixKeyTokens)
    }

    public init(config: ServerConfig) {
        self.init(
            maxPrefixCachesPerModel: config.maxPrefixCachesPerModel,
            maxPrefixKeyTokens: config.maxPrefixKeyTokens
        )
    }
}
