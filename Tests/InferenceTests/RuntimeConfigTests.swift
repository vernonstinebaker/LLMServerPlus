import Foundation
import Inference
import LLMServerModels
import Testing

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

    @Test("policy .int8 forces kvBits to 8 regardless of headroom")
    func policyInt8ForcesKvBits() async {
        let config = await RuntimeConfig.snapshot(modelWeightsBytes: 0, policy: .int8)
        #expect(config.kvBits == 8)
        #expect(config.quantStart == 512)
    }

    @Test("policy .none forces kvBits to nil regardless of headroom")
    func policyNoneForceNilKvBits() async {
        let modelWeightsBytes = Int64(ProcessInfo.processInfo.physicalMemory) - (8 * 1024 * 1024 * 1024)
        let config = await RuntimeConfig.snapshot(modelWeightsBytes: modelWeightsBytes, policy: .disabled)
        #expect(config.kvBits == nil)
        #expect(config.quantStart == 0)
    }

    @Test("policy .auto defaults to RAM-based detection")
    func policyAutoUsesRamDetection() async {
        let autoConfig = await RuntimeConfig.snapshot(modelWeightsBytes: 0)
        let explicitAutoConfig = await RuntimeConfig.snapshot(modelWeightsBytes: 0, policy: .auto)
        #expect(autoConfig.kvBits == explicitAutoConfig.kvBits)
    }
}
