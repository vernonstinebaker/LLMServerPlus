import Foundation
import LLMServerModels
import Testing

struct InsightsStatsTests {
    private func makeEntry(
        statusCode: Int = 200,
        model: String? = nil,
        promptTokens: Int? = nil,
        completionTokens: Int? = nil,
        tokensPerSecond: Double? = nil,
        timestamp: Date = Date()
    ) -> RequestLogEntry {
        RequestLogEntry(
            id: UUID().uuidString,
            timestamp: timestamp,
            method: "POST",
            path: "/v1/chat/completions",
            statusCode: statusCode,
            durationMs: 100,
            model: model,
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            tokensPerSecond: tokensPerSecond,
            finishReason: nil
        )
    }

    @Test("Empty entries produces zero/nil stats")
    func emptyEntries() {
        let stats = InsightsStats(entries: [])
        #expect(stats.totalRequests == 0)
        #expect(stats.successCount == 0)
        #expect(stats.totalCompletionTokens == 0)
        #expect(stats.totalPromptTokens == 0)
        #expect(stats.avgTokensPerSecond == nil)
        #expect(stats.topModel == nil)
        #expect(stats.topModelCount == 0)
        #expect(stats.successRate == nil)
        #expect(stats.trackingSince == nil)
        #expect(stats.speedSampleCount == 0)
        #expect(stats.queueWaitSampleCount == 0)
        #expect(stats.avgQueueWaitMs == nil)
    }

    @Test("Average queue wait is mean of available samples")
    func avgQueueWaitMs() {
        let entries = [
            makeEntry(),
            RequestLogEntry(
                method: "POST",
                path: "/v1/chat/completions",
                statusCode: 200,
                durationMs: 100,
                queueWaitMs: 10
            ),
            RequestLogEntry(
                method: "POST",
                path: "/v1/chat/completions",
                statusCode: 200,
                durationMs: 100,
                queueWaitMs: 30
            )
        ]
        let stats = InsightsStats(entries: entries)
        #expect(stats.queueWaitSampleCount == 2)
        #expect(stats.avgQueueWaitMs == 20)
    }

    @Test("Counts all requests")
    func totalRequestCount() {
        let entries = (0 ..< 5).map { _ in makeEntry() }
        let stats = InsightsStats(entries: entries)
        #expect(stats.totalRequests == 5)
    }

    @Test("Success rate is percentage of 2xx responses")
    func successRate() {
        let entries = [
            makeEntry(statusCode: 200),
            makeEntry(statusCode: 201),
            makeEntry(statusCode: 400),
            makeEntry(statusCode: 500)
        ]
        let stats = InsightsStats(entries: entries)
        #expect(stats.successCount == 2)
        #expect(stats.successRate == 50.0)
    }

    @Test("Success rate is nil for zero entries")
    func successRateNilWhenEmpty() {
        let stats = InsightsStats(entries: [])
        #expect(stats.successRate == nil)
    }

    @Test("Top model is the most frequent model name")
    func topModel() {
        let entries = [
            makeEntry(model: "modelA"),
            makeEntry(model: "modelB"),
            makeEntry(model: "modelA"),
            makeEntry(model: "modelA")
        ]
        let stats = InsightsStats(entries: entries)
        #expect(stats.topModel == "modelA")
        #expect(stats.topModelCount == 3)
    }

    @Test("Top model is nil when no entries have a model")
    func topModelNilWhenNoModel() {
        let entries = [makeEntry(), makeEntry()]
        let stats = InsightsStats(entries: entries)
        #expect(stats.topModel == nil)
        #expect(stats.topModelCount == 0)
    }

    @Test("Token counts are summed across entries")
    func tokenCounts() {
        let entries = [
            makeEntry(promptTokens: 100, completionTokens: 50),
            makeEntry(promptTokens: 200, completionTokens: 75),
            makeEntry()
        ]
        let stats = InsightsStats(entries: entries)
        #expect(stats.totalPromptTokens == 300)
        #expect(stats.totalCompletionTokens == 125)
    }

    @Test("Average tokens per second is mean of available samples")
    func avgTokensPerSecond() {
        let entries = [
            makeEntry(tokensPerSecond: 100.0),
            makeEntry(tokensPerSecond: 200.0),
            makeEntry()
        ]
        let stats = InsightsStats(entries: entries)
        #expect(stats.speedSampleCount == 2)
        #expect(stats.avgTokensPerSecond == 150.0)
    }

    @Test("Average tokens per second is nil when no speed samples")
    func avgSpeedNilWhenNoSamples() {
        let entries = [makeEntry(), makeEntry()]
        let stats = InsightsStats(entries: entries)
        #expect(stats.avgTokensPerSecond == nil)
    }

    @Test("Tracking since is the earliest timestamp")
    func trackingSince() {
        let now = Date()
        let earlier = now.addingTimeInterval(-3600)
        let entries = [
            makeEntry(timestamp: now),
            makeEntry(timestamp: earlier)
        ]
        let stats = InsightsStats(entries: entries)
        #expect(stats.trackingSince == earlier)
    }

    @Test("formatTokenCount formats small numbers as-is")
    func formatSmallCount() {
        #expect(InsightsStats.formatTokenCount(0) == "0")
        #expect(InsightsStats.formatTokenCount(999) == "999")
    }

    @Test("formatTokenCount formats thousands with K suffix")
    func formatThousands() {
        #expect(InsightsStats.formatTokenCount(1000) == "1.0K")
        #expect(InsightsStats.formatTokenCount(1500) == "1.5K")
        #expect(InsightsStats.formatTokenCount(999_999) == "1000.0K")
    }

    @Test("formatTokenCount formats millions with M suffix")
    func formatMillions() {
        #expect(InsightsStats.formatTokenCount(1_000_000) == "1.0M")
        #expect(InsightsStats.formatTokenCount(2_500_000) == "2.5M")
    }

    @Test("sortedEntries sorts by date ascending")
    func sortByDateAscending() {
        let now = Date()
        let e1 = makeEntry(timestamp: now.addingTimeInterval(-100))
        let e2 = makeEntry(timestamp: now.addingTimeInterval(-200))
        let e3 = makeEntry(timestamp: now)
        let sorted = InsightsStats.sort([e1, e2, e3], by: .date, ascending: true)
        #expect(sorted[0].timestamp == e2.timestamp)
        #expect(sorted[1].timestamp == e1.timestamp)
        #expect(sorted[2].timestamp == e3.timestamp)
    }

    @Test("sortedEntries sorts by date descending")
    func sortByDateDescending() {
        let now = Date()
        let e1 = makeEntry(timestamp: now.addingTimeInterval(-100))
        let e2 = makeEntry(timestamp: now.addingTimeInterval(-200))
        let sorted = InsightsStats.sort([e1, e2], by: .date, ascending: false)
        #expect(sorted[0].timestamp == e1.timestamp)
        #expect(sorted[1].timestamp == e2.timestamp)
    }

    @Test("sortedEntries sorts by model ascending (nil last)")
    func sortByModelAscending() {
        let eNil = makeEntry(model: nil)
        let eB = makeEntry(model: "b-model")
        let eA = makeEntry(model: "a-model")
        let sorted = InsightsStats.sort([eNil, eB, eA], by: .model, ascending: true)
        #expect(sorted[0].model == "a-model")
        #expect(sorted[1].model == "b-model")
        #expect(sorted[2].model == nil)
    }

    @Test("sortedEntries sorts by completion tokens descending")
    func sortByCompletionDescending() {
        let e10 = makeEntry(completionTokens: 10)
        let e200 = makeEntry(completionTokens: 200)
        let eNil = makeEntry(completionTokens: nil)
        let sorted = InsightsStats.sort([e10, eNil, e200], by: .completion, ascending: false)
        #expect(sorted[0].completionTokens == 200)
        #expect(sorted[1].completionTokens == 10)
        #expect(sorted[2].completionTokens == nil)
    }

    @Test("sortedEntries sorts by prompt tokens ascending")
    func sortByPromptAscending() {
        let e50 = makeEntry(promptTokens: 50)
        let e10 = makeEntry(promptTokens: 10)
        let sorted = InsightsStats.sort([e50, e10], by: .prompt, ascending: true)
        #expect(sorted[0].promptTokens == 10)
        #expect(sorted[1].promptTokens == 50)
    }

    @Test("sortedEntries sorts by speed descending")
    func sortBySpeedDescending() {
        let eFast = makeEntry(tokensPerSecond: 99.0)
        let eSlow = makeEntry(tokensPerSecond: 10.0)
        let eNil = makeEntry(tokensPerSecond: nil)
        let sorted = InsightsStats.sort([eSlow, eNil, eFast], by: .speed, ascending: false)
        #expect(sorted[0].tokensPerSecond == 99.0)
        #expect(sorted[1].tokensPerSecond == 10.0)
        #expect(sorted[2].tokensPerSecond == nil)
    }

    @Test("sortedEntries sorts by status ascending")
    func sortByStatusAscending() {
        let e200 = makeEntry(statusCode: 200)
        let e500 = makeEntry(statusCode: 500)
        let e400 = makeEntry(statusCode: 400)
        let sorted = InsightsStats.sort([e500, e200, e400], by: .status, ascending: true)
        #expect(sorted[0].statusCode == 200)
        #expect(sorted[1].statusCode == 400)
        #expect(sorted[2].statusCode == 500)
    }
}
