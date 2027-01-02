import Foundation
@testable import Inference
import LLMServerModels
import Testing

struct LocalMetricsCollectorTests {
    @Test("tracks streaming TTFT, live decode TPS, and promptIncludesCached counters")
    func tracksStreamingLifecycle() async {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let collector = LocalMetricsCollector(processStartTimeSeconds: start.timeIntervalSince1970)
        let reqID = UUID()

        await collector.beginRequest(id: reqID, model: "org/model-a", startedAt: start)
        let prefillSnap = await collector.snapshot(MetricsSnapshotInputs(
            queueStatus: QueueStatusSnapshot(queueDepth: 0, activeSlots: 1, queueCapacity: 4, slotCapacity: 1),
            prefixCache: PrefixCacheStats(),
            now: start.addingTimeInterval(0.05)
        ))
        #expect(prefillSnap.throughput.activePrefilling == 1)
        #expect(prefillSnap.throughput.activeDecoding == 0)
        #expect(prefillSnap.throughput.liveDecodeTokensPerSecond == 0)

        let firstToken = start.addingTimeInterval(0.2)
        await collector.recordStreamChunk(id: reqID, at: firstToken)
        await collector.recordStreamChunk(id: reqID, at: firstToken.addingTimeInterval(0.5))
        await collector.recordStreamChunk(id: reqID, at: firstToken.addingTimeInterval(1.0))

        let decodingSnap = await collector.snapshot(MetricsSnapshotInputs(
            queueStatus: QueueStatusSnapshot(queueDepth: 0, activeSlots: 1, queueCapacity: 4, slotCapacity: 1),
            prefixCache: PrefixCacheStats(),
            now: firstToken.addingTimeInterval(1.0)
        ))
        #expect(decodingSnap.throughput.activePrefilling == 0)
        #expect(decodingSnap.throughput.activeDecoding == 1)
        #expect(decodingSnap.throughput.liveDecodeTokensPerSecond == 3.0)
        #expect(decodingSnap.ttftSeconds.count == 1)

        await collector.completeRequest(CompletionMetricsRecord(
            id: reqID,
            model: "org/model-a",
            promptTokens: 100,
            cachedPromptTokens: 40,
            completionTokens: 21,
            status: .ok,
            stats: GenerationRuntimeStats(
                decodeTokensPerSecond: 40.0,
                promptTokensPerSecond: 200.0,
                generateTimeSeconds: 0.5,
                promptTimeSeconds: 0.2,
                proposedDraftTokens: 16,
                acceptedDraftTokens: 12
            )
        ))

        let doneSnap = await collector.snapshot(MetricsSnapshotInputs(
            queueStatus: QueueStatusSnapshot(queueDepth: 0, activeSlots: 0, queueCapacity: 4, slotCapacity: 1),
            prefixCache: PrefixCacheStats(),
            now: firstToken.addingTimeInterval(2.0)
        ))
        #expect(doneSnap.throughput.activePrefilling == 0)
        #expect(doneSnap.throughput.activeDecoding == 0)
        #expect(doneSnap.throughput.liveDecodeTokensPerSecond == 0)
        #expect(doneSnap.throughput.lastDecodeTokensPerSecond == 40.0)
        #expect(doneSnap.throughput.lastPrefillTokensPerSecond == 200.0)
        #expect(doneSnap.throughput.lastModel == "org/model-a")
        #expect(doneSnap.tpotSeconds.count == 1)
        #expect(abs(doneSnap.tpotSeconds.sum - 0.025) < 0.0001)
        let counters = doneSnap.modelCounters.first
        #expect(counters?.promptTokens == 100)
        #expect(counters?.cachedPromptTokens == 40)
        #expect(counters?.generationTokens == 21)
        #expect(counters?.completedRequests == 1)
        #expect(counters?.specDraftTokens == 16)
        #expect(counters?.specAcceptedTokens == 12)
    }

    @Test("abortRequest clears active gauges and is idempotent")
    func abortClearsActiveAndIsIdempotent() async {
        let collector = LocalMetricsCollector(processStartTimeSeconds: 1_700_000_000)
        let reqID = UUID()
        await collector.beginRequest(id: reqID, model: "org/model-b")
        await collector.abortRequest(id: reqID, model: "org/model-b", cancelled: true)
        await collector.abortRequest(id: reqID, model: "org/model-b", cancelled: false)

        let snap = await collector.snapshot(MetricsSnapshotInputs(
            queueStatus: QueueStatusSnapshot(queueDepth: 0, activeSlots: 0, queueCapacity: 4, slotCapacity: 1),
            prefixCache: PrefixCacheStats()
        ))
        #expect(snap.throughput.activePrefilling == 0)
        #expect(snap.throughput.activeDecoding == 0)
        #expect(snap.modelCounters.first?.cancelledRequests == 1)
        #expect(snap.modelCounters.first?.failedRequests == 0)
    }

    @Test("histogram ignores negative and non-finite samples")
    func histogramIgnoresInvalidSamples() {
        var hist = PrometheusHistogram(bounds: [0.1, 0.5])
        hist.observe(-1.0)
        hist.observe(.nan)
        hist.observe(.infinity)
        hist.observe(0.05)
        hist.observe(1.0)
        let snap = hist.snapshot()
        #expect(snap.count == 2)
        #expect(abs(snap.sum - 1.05) < 0.0001)
        #expect(snap.buckets[0].count == 1)
        #expect(snap.buckets[1].count == 1)
    }
}
