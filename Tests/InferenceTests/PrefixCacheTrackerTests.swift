@testable import Inference
import LLMServerModels
import Testing

struct PrefixCacheTrackerTests {
    @Test("first lookup records prefix miss and commit warms prefix entry")
    func firstLookupMissThenWarmup() {
        var tracker = PrefixCacheTracker()
        let outcome = tracker.recordLookup(modelName: "model-a", sessionId: nil, cacheHint: "hash-a")
        #expect(outcome.prefixMiss)
        #expect(!outcome.prefixHit)
        tracker.commit(modelName: "model-a", sessionId: nil, cacheHint: "hash-a", maxPrefixCachesPerModel: 2)
        let stats = tracker.makeStats(invalidations: 0)
        #expect(stats.warmups == 1)
    }

    @Test("second lookup with stable prefix records prefix hit")
    func stablePrefixHitOnSecondLookup() {
        var tracker = PrefixCacheTracker()
        tracker.recordLookup(modelName: "model-a", sessionId: "session-1", cacheHint: "hash-a")
        tracker.commit(modelName: "model-a", sessionId: "session-1", cacheHint: "hash-a", maxPrefixCachesPerModel: 2)

        let outcome = tracker.recordLookup(modelName: "model-a", sessionId: "session-2", cacheHint: "hash-a")
        #expect(outcome.sessionMiss)
        #expect(outcome.prefixHit)
        #expect(!outcome.prefixMiss)
        let stats = tracker.makeStats(invalidations: 0)
        #expect(stats.prefixCacheHits == 1)
        #expect(stats.prefixCacheMisses == 1)
    }

    @Test("changed prefix records prefix miss")
    func changedPrefixMiss() {
        var tracker = PrefixCacheTracker()
        tracker.recordLookup(modelName: "model-a", sessionId: nil, cacheHint: "hash-a")
        tracker.commit(modelName: "model-a", sessionId: nil, cacheHint: "hash-a", maxPrefixCachesPerModel: 2)

        let outcome = tracker.recordLookup(modelName: "model-a", sessionId: nil, cacheHint: "hash-b")
        #expect(outcome.prefixMiss)
        let stats = tracker.makeStats(invalidations: 0)
        #expect(stats.prefixCacheMisses == 2)
    }

    @Test("same session records session hit without prefix lookup")
    func sameSessionHitSkipsPrefixLookup() {
        var tracker = PrefixCacheTracker()
        tracker.recordLookup(modelName: "model-a", sessionId: "session-1", cacheHint: "hash-a")
        tracker.commit(modelName: "model-a", sessionId: "session-1", cacheHint: "hash-a", maxPrefixCachesPerModel: 2)

        let outcome = tracker.recordLookup(modelName: "model-a", sessionId: "session-1", cacheHint: "hash-a")
        #expect(outcome.sessionHit)
        #expect(!outcome.sessionMiss)
        #expect(!outcome.prefixHit)
        #expect(!outcome.prefixMiss)
        let stats = tracker.makeStats(invalidations: 0)
        #expect(stats.sessionCacheHits == 1)
        #expect(stats.prefixCacheHits == 0)
    }

    @Test("session and prefix counters populate independently across scenarios")
    func sessionAndPrefixCountersIndependent() {
        var tracker = PrefixCacheTracker()
        tracker.recordLookup(modelName: "model-a", sessionId: "session-1", cacheHint: "hash-a")
        tracker.commit(modelName: "model-a", sessionId: "session-1", cacheHint: "hash-a", maxPrefixCachesPerModel: 2)
        tracker.recordLookup(modelName: "model-a", sessionId: "session-1", cacheHint: "hash-a")
        tracker.recordLookup(modelName: "model-a", sessionId: "session-2", cacheHint: "hash-a")

        let stats = tracker.makeStats(invalidations: 0)
        #expect(stats.sessionCacheHits == 1)
        #expect(stats.sessionCacheMisses == 2)
        #expect(stats.prefixCacheHits == 1)
        #expect(stats.prefixCacheMisses == 1)
    }

    @Test("clear removes model-scoped session and prefix entries")
    func clearResetsModelEntries() {
        var tracker = PrefixCacheTracker()
        tracker.recordLookup(modelName: "model-a", sessionId: "session-1", cacheHint: "hash-a")
        tracker.commit(modelName: "model-a", sessionId: "session-1", cacheHint: "hash-a", maxPrefixCachesPerModel: 2)
        tracker.clear(modelName: "model-a")

        let outcome = tracker.recordLookup(modelName: "model-a", sessionId: "session-1", cacheHint: "hash-a")
        #expect(outcome.sessionMiss)
        #expect(outcome.prefixMiss)
    }

    @Test("makeStats reports authoritative availability")
    func makeStatsAuthoritative() {
        let stats = PrefixCacheTracker().makeStats(invalidations: 2)
        #expect(stats.availability == .authoritative)
        #expect(stats.limitation.isEmpty)
        #expect(stats.invalidations == 2)
    }
}
