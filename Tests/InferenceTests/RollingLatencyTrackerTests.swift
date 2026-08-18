import Foundation
@testable import Inference
import LLMServerModels
import Testing

struct RollingLatencyTrackerTests {
    @Test("tracker records TTFT samples and enforces window capacity")
    func trackerRecordsAndCapsSamples() async {
        let tracker = RollingLatencyTracker(capacity: 3)
        await tracker.recordTTFT(milliseconds: 10)
        await tracker.recordTTFT(milliseconds: 20)
        await tracker.recordTTFT(milliseconds: 30)
        await tracker.recordTTFT(milliseconds: 40)

        let diagnostics = await tracker.diagnostics()
        #expect(diagnostics.sampleCount == 3)
        #expect(diagnostics.windowCapacity == 3)
        #expect(diagnostics.p50TTFTMs == 30)
        #expect(diagnostics.p95TTFTMs == 40)
    }

    @Test("tracker ignores negative samples")
    func trackerIgnoresNegativeSamples() async {
        let tracker = RollingLatencyTracker(capacity: 10)
        await tracker.recordTTFT(milliseconds: -1)
        let diagnostics = await tracker.diagnostics()
        #expect(diagnostics.sampleCount == 0)
        #expect(diagnostics.p50TTFTMs == nil)
    }
}
