public struct PrefixCacheStats: Sendable, Codable, Equatable {
    public var hits: Int
    public var misses: Int
    public var warmups: Int
    public var invalidations: Int
    public var sessionCacheHits: Int
    public var sessionCacheMisses: Int
    public var prefixCacheHits: Int
    public var prefixCacheMisses: Int

    public init(
        hits: Int = 0,
        misses: Int = 0,
        warmups: Int = 0,
        invalidations: Int = 0,
        sessionCacheHits: Int = 0,
        sessionCacheMisses: Int = 0,
        prefixCacheHits: Int = 0,
        prefixCacheMisses: Int = 0
    ) {
        self.hits = hits
        self.misses = misses
        self.warmups = warmups
        self.invalidations = invalidations
        self.sessionCacheHits = sessionCacheHits
        self.sessionCacheMisses = sessionCacheMisses
        self.prefixCacheHits = prefixCacheHits
        self.prefixCacheMisses = prefixCacheMisses
    }
}
