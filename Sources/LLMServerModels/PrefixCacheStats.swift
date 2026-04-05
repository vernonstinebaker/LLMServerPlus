public struct PrefixCacheStats: Sendable, Codable, Equatable {
    public var hits: Int
    public var misses: Int
    public var warmups: Int
    public var invalidations: Int

    public init(hits: Int = 0, misses: Int = 0, warmups: Int = 0, invalidations: Int = 0) {
        self.hits = hits
        self.misses = misses
        self.warmups = warmups
        self.invalidations = invalidations
    }
}
