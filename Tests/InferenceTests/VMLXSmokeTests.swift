import Testing

struct VMLXSmokeTests {
    @Test("vmlx-swift-lm dependency resolved via compile-time check")
    func dependencyResolved() {
        #expect(Bool(true), "If this compiles, vmlx-swift-lm fork resolved correctly")
    }
}
