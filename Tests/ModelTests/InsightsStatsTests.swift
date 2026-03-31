import Testing
import Foundation
import LLMServerModels

@Suite("InsightsStats Tests")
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
    }

    @Test("Counts all requests")
    func totalRequestCount() {
        let entries = (0..<5).map { _ in makeEntry() }
        let stats = InsightsStats(entries: entries)
        #expect(stats.totalRequests == 5)
    }

    @Test("Success rate is percentage of 2xx responses")
    func successRate() {
        let entries = [
            makeEntry(statusCode: 200),
            makeEntry(statusCode: 201),
            makeEntry(statusCode: 400),
            makeEntry(statusCode: 500),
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
            makeEntry(model: "modelA"),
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
            makeEntry(),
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
            makeEntry(),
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
            makeEntry(timestamp: earlier),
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
        #expect(InsightsStats.formatTokenCount(1_000) == "1.0K")
        #expect(InsightsStats.formatTokenCount(1_500) == "1.5K")
        #expect(InsightsStats.formatTokenCount(999_999) == "1000.0K")
    }

    @Test("formatTokenCount formats millions with M suffix")
    func formatMillions() {
        #expect(InsightsStats.formatTokenCount(1_000_000) == "1.0M")
        #expect(InsightsStats.formatTokenCount(2_500_000) == "2.5M")
    }
}
