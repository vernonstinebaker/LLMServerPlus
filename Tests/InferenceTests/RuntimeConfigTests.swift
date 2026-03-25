import Foundation
import Testing
import Inference

@Suite("RuntimeConfig Tests")
struct RuntimeConfigTests {
    @Test("snapshot enables KV quantization under low headroom")
    func lowHeadroomSnapshot() async {
        let modelWeightsBytes = Int64(ProcessInfo.processInfo.physicalMemory) - (8 * 1024 * 1024 * 1024)
        let config = await RuntimeConfig.snapshot(modelWeightsBytes: modelWeightsBytes)

        #expect(config.kvBits == 8)
        #expect(config.quantStart == 512)
    }

    @Test("makeParameters carries configured values")
    func makeParametersUsesConfig() {
        let config = RuntimeConfig(topP: 0.9, kvBits: 8, kvGroup: 64, quantStart: 256, maxKV: 8192, prefillStep: 1024)

        let parameters = config.makeParameters(temperature: 0.4, maxTokens: 123, repetitionPenalty: 1.1)

        #expect(parameters.maxTokens == 123)
        #expect(parameters.maxKVSize == 8192)
        #expect(parameters.kvBits == 8)
        #expect(parameters.kvGroupSize == 64)
        #expect(parameters.quantizedKVStart == 256)
        #expect(parameters.temperature == 0.4)
        #expect(parameters.topP == 0.9)
        #expect(parameters.prefillStepSize == 1024)
        #expect(parameters.repetitionPenalty == 1.1)
    }
}
