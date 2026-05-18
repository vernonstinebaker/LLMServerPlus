import MLXLMCommon
import Testing

struct VMLXSmokeTests {
    @Test("GenerateParameters exposes expected vmlx defaults")
    func generateParametersExposeExpectedDefaults() {
        let parameters = GenerateParameters()

        #expect(parameters.enableCompiledBatchDecode == false)
        #expect(parameters.compiledBatchBuckets == [1, 2, 4])
        #expect(parameters.kvMode == .none)
        #expect(parameters.draftStrategy == nil)
    }
}
