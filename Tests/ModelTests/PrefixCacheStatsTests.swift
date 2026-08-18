import Foundation
import LLMServerModels
import Testing

struct PrefixCacheStatsTests {
    @Test("PrefixCacheStats encode/decode round-trips explicit cache counters")
    func codableRoundTrip() throws {
        let stats = PrefixCacheStats(
            hits: 12,
            misses: 3,
            warmups: 2,
            invalidations: 1,
            sessionCacheHits: 7,
            sessionCacheMisses: 4,
            prefixCacheHits: 5,
            prefixCacheMisses: 2,
            availability: .authoritative,
            limitation: ""
        )

        let data = try JSONCoding.encode(stats)
        let decoded = try JSONCoding.decode(PrefixCacheStats.self, from: data)

        #expect(decoded == stats)
    }
}
