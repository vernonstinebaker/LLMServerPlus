@testable import Inference
import Testing

struct WiredMemoryIntegrationTests {
    @Test("wired limit megabytes convert to bytes")
    func wiredLimitConvertsToBytes() {
        #expect(WiredMemoryIntegration.limitBytes(forMegabytes: 4096) == 4096 * 1024 * 1024)
    }

    @Test("nil and non-positive wired limits are ignored")
    func invalidWiredLimitsIgnored() {
        #expect(WiredMemoryIntegration.limitBytes(forMegabytes: nil) == nil)
        #expect(WiredMemoryIntegration.limitBytes(forMegabytes: 0) == nil)
        #expect(WiredMemoryIntegration.limitBytes(forMegabytes: -1) == nil)
    }
}
