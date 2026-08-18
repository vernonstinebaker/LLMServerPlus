import Foundation
import LLMServerModels

actor RollingLatencyTracker {
    private var ttftSamples: [Double] = []
    private let capacity: Int

    init(capacity: Int = 256) {
        self.capacity = max(1, capacity)
    }

    func recordTTFT(milliseconds: Double) {
        guard milliseconds >= 0 else { return }
        ttftSamples.append(milliseconds)
        if ttftSamples.count > capacity {
            ttftSamples.removeFirst(ttftSamples.count - capacity)
        }
    }

    func diagnostics() -> RollingLatencyDiagnostics {
        RollingLatencyDiagnostics.from(samples: ttftSamples, windowCapacity: capacity)
    }
}
