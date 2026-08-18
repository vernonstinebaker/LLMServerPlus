public struct PrefixCacheStats: Sendable, Codable, Equatable {
    public var hits: Int
    public var misses: Int
    public var warmups: Int
    public var invalidations: Int
    public var sessionCacheHits: Int
    public var sessionCacheMisses: Int
    public var prefixCacheHits: Int
    public var prefixCacheMisses: Int
    public var availability: Availability
    public var limitation: String

    public enum Availability: String, Codable, Sendable {
        case limited
        case authoritative
    }

    public init(
        hits: Int = 0,
        misses: Int = 0,
        warmups: Int = 0,
        invalidations: Int = 0,
        sessionCacheHits: Int = 0,
        sessionCacheMisses: Int = 0,
        prefixCacheHits: Int = 0,
        prefixCacheMisses: Int = 0,
        availability: Availability = .limited,
        limitation: String = "Raw backend counters may be flat or incomplete; no cache hit rate is authoritative."
    ) {
        self.hits = hits
        self.misses = misses
        self.warmups = warmups
        self.invalidations = invalidations
        self.sessionCacheHits = sessionCacheHits
        self.sessionCacheMisses = sessionCacheMisses
        self.prefixCacheHits = prefixCacheHits
        self.prefixCacheMisses = prefixCacheMisses
        self.availability = availability
        self.limitation = limitation
    }

    private enum CodingKeys: String, CodingKey {
        case hits, misses, warmups, invalidations, sessionCacheHits, sessionCacheMisses
        case prefixCacheHits, prefixCacheMisses, availability, limitation
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            hits: container.decodeIfPresent(Int.self, forKey: .hits) ?? 0,
            misses: container.decodeIfPresent(Int.self, forKey: .misses) ?? 0,
            warmups: container.decodeIfPresent(Int.self, forKey: .warmups) ?? 0,
            invalidations: container.decodeIfPresent(Int.self, forKey: .invalidations) ?? 0,
            sessionCacheHits: container.decodeIfPresent(Int.self, forKey: .sessionCacheHits) ?? 0,
            sessionCacheMisses: container.decodeIfPresent(Int.self, forKey: .sessionCacheMisses) ?? 0,
            prefixCacheHits: container.decodeIfPresent(Int.self, forKey: .prefixCacheHits) ?? 0,
            prefixCacheMisses: container.decodeIfPresent(Int.self, forKey: .prefixCacheMisses) ?? 0,
            availability: container.decodeIfPresent(Availability.self, forKey: .availability) ?? .limited,
            limitation: container.decodeIfPresent(String.self, forKey: .limitation)
                ?? "Raw backend counters may be flat or incomplete; no cache hit rate is authoritative."
        )
    }
}
