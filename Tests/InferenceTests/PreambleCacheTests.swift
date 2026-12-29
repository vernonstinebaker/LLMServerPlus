import Foundation
@testable import Inference
import Testing

struct PreambleCacheTests {
    private actor ClearRecorder {
        var cleared: [String] = []
        func record(_ id: String) {
            cleared.append(id)
        }
    }

    @Test("evicts least-recently-used anchor when capacity is exceeded")
    func evictsLeastRecentlyUsedAnchor() async {
        let cache = PreambleCache(maxEntries: 2)
        let recorder = ClearRecorder()
        let keyA = PreambleCacheKey(modelName: "qwen4", digest: "a")
        let keyB = PreambleCacheKey(modelName: "qwen4", digest: "b")
        let keyC = PreambleCacheKey(modelName: "qwen4", digest: "c")

        await cache._testInsertAnchor(key: keyA, onClear: { await recorder.record("a") })
        try? await Task.sleep(for: .milliseconds(5))
        await cache._testInsertAnchor(key: keyB, onClear: { await recorder.record("b") })
        try? await Task.sleep(for: .milliseconds(5))
        await cache._testTouch(key: keyA)
        try? await Task.sleep(for: .milliseconds(5))
        await cache._testInsertAnchor(key: keyC, onClear: { await recorder.record("c") })

        #expect(await cache.debugEntryCount() == 2)
        #expect(await cache.debugContains(key: keyA))
        #expect(await !(cache.debugContains(key: keyB)))
        #expect(await cache.debugContains(key: keyC))
        #expect(await recorder.cleared == ["b"])
    }

    @Test("handles maxEntries of 1 cleanly")
    func handlesCapacityOne() async {
        let cache = PreambleCache(maxEntries: 1)
        let recorder = ClearRecorder()
        let keyA = PreambleCacheKey(modelName: "qwen4", digest: "a")
        let keyB = PreambleCacheKey(modelName: "qwen4", digest: "b")

        await cache._testInsertAnchor(key: keyA, onClear: { await recorder.record("a") })
        try? await Task.sleep(for: .milliseconds(5))
        await cache._testInsertAnchor(key: keyB, onClear: { await recorder.record("b") })

        #expect(await cache.debugEntryCount() == 1)
        #expect(await !(cache.debugContains(key: keyA)))
        #expect(await cache.debugContains(key: keyB))
        #expect(await recorder.cleared == ["a"])
    }

    @Test("clearModel only removes entries matching that model name")
    func clearModelScopesByModelName() async {
        let cache = PreambleCache(maxEntries: 4)
        let recorder = ClearRecorder()
        let qwenKey = PreambleCacheKey(modelName: "qwen4", digest: "1")
        let otherKey = PreambleCacheKey(modelName: "qwen3.8", digest: "1")

        await cache._testInsertAnchor(key: qwenKey, onClear: { await recorder.record("qwen4") })
        await cache._testInsertAnchor(key: otherKey, onClear: { await recorder.record("qwen3.8") })

        await cache.clearModel("qwen4")

        #expect(await cache.debugEntryCount() == 1)
        #expect(await !(cache.debugContains(key: qwenKey)))
        #expect(await cache.debugContains(key: otherKey))
        #expect(await recorder.cleared == ["qwen4"])
    }

    @Test("clearAll removes and clears every anchor")
    func clearAllRemovesEverything() async {
        let cache = PreambleCache(maxEntries: 4)
        let recorder = ClearRecorder()
        let keyA = PreambleCacheKey(modelName: "qwen4", digest: "1")
        let keyB = PreambleCacheKey(modelName: "qwen3.8", digest: "2")

        await cache._testInsertAnchor(key: keyA, onClear: { await recorder.record("a") })
        await cache._testInsertAnchor(key: keyB, onClear: { await recorder.record("b") })

        await cache.clearAll()

        #expect(await cache.debugEntryCount() == 0)
        #expect(await recorder.cleared.count == 2)
    }

    @Test("hit and miss counters update on lookup")
    func tracksHitAndMissCounters() async {
        let cache = PreambleCache(maxEntries: 2)
        let keyA = PreambleCacheKey(modelName: "qwen4", digest: "a")
        let keyMissing = PreambleCacheKey(modelName: "qwen4", digest: "missing")

        await cache._testInsertAnchor(key: keyA, onClear: {})
        await cache._testTouch(key: keyA)
        await cache._testTouch(key: keyMissing)

        #expect(await cache.debugHitCount() == 1)
        #expect(await cache.debugMissCount() == 1)
    }
}
