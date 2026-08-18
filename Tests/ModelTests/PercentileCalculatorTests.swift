import Foundation
import LLMServerModels
import Testing

struct PercentileCalculatorTests {
    @Test("p50 returns middle value for odd sample count")
    func p50OddSamples() {
        #expect(PercentileCalculator.p50([30, 10, 20, 50, 40]) == 30)
    }

    @Test("p95 returns high percentile for sorted samples")
    func p95Samples() {
        #expect(PercentileCalculator.p95([10, 20, 30, 40, 50]) == 50)
    }

    @Test("p99 returns highest value for small fixture")
    func p99Samples() {
        #expect(PercentileCalculator.p99([10, 20, 30, 40, 50]) == 50)
    }

    @Test("empty samples return nil")
    func emptySamples() {
        #expect(PercentileCalculator.p50([]) == nil)
        #expect(PercentileCalculator.p95([]) == nil)
        #expect(PercentileCalculator.p99([]) == nil)
    }
}

struct RollingLatencyDiagnosticsTests {
    @Test("rolling diagnostics compute p50 and p95 from samples")
    func rollingDiagnosticsFromSamples() {
        let diagnostics = RollingLatencyDiagnostics.from(samples: [100, 200, 300, 400, 500], windowCapacity: 256)
        #expect(diagnostics.sampleCount == 5)
        #expect(diagnostics.windowCapacity == 256)
        #expect(diagnostics.p50TTFTMs == 300)
        #expect(diagnostics.p95TTFTMs == 500)
        #expect(diagnostics.limitation == RollingLatencyDiagnostics.nonAuthoritativeLimitation)
    }
}
