import Foundation
import LLMServerModels
import NIOHTTP1
@testable import ServerCore
import Testing

struct DiagnosticsHandlerTests {
    @Test("handleCacheStats returns ok with encoded stats")
    func handleCacheStatsReturnsOk() async throws {
        let stats = PrefixCacheStats(
            hits: 7,
            misses: 3,
            warmups: 2,
            invalidations: 1,
            sessionCacheHits: 4,
            sessionCacheMisses: 2,
            prefixCacheHits: 3,
            prefixCacheMisses: 1
        )
        let handler = DiagnosticsHandler(statsProvider: { stats })
        let (status, body) = await handler.handleCacheStats()
        #expect(status == .ok)
        let data = try #require(body.data(using: .utf8))
        let decoded = try JSONDecoder().decode(PrefixCacheStats.self, from: data)
        #expect(decoded.hits == 7)
        #expect(decoded.misses == 3)
        #expect(decoded.warmups == 2)
        #expect(decoded.invalidations == 1)
        #expect(decoded.sessionCacheHits == 4)
        #expect(decoded.sessionCacheMisses == 2)
        #expect(decoded.prefixCacheHits == 3)
        #expect(decoded.prefixCacheMisses == 1)
    }

    @Test("handleCacheStats with zero stats returns all zeros")
    func handleCacheStatsZeroStats() async throws {
        let handler = DiagnosticsHandler(statsProvider: { PrefixCacheStats() })
        let (status, body) = await handler.handleCacheStats()
        #expect(status == .ok)
        let data = try #require(body.data(using: .utf8))
        let decoded = try JSONDecoder().decode(PrefixCacheStats.self, from: data)
        #expect(decoded == PrefixCacheStats())
    }
}
