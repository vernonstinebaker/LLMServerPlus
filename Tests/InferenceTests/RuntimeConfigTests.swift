import Foundation
@testable import Inference
import LLMServerModels
import Testing

struct RuntimeConfigTests {
    @Test("RuntimeConfig defaults to scoped new stream mode")
    func defaultStreamMode() {
        let config = RuntimeConfig(topP: 1.0, kvBits: nil, kvGroup: 64, quantStart: 0, maxKV: nil, prefillStep: 512)
        #expect(config.streamMode == .scopedNewStream)
    }

    @Test("RuntimeConfig stores selected stream mode")
    func storesStreamMode() {
        let config = RuntimeConfig(
            topP: 1.0,
            kvBits: nil,
            kvGroup: 64,
            quantStart: 0,
            maxKV: nil,
            prefillStep: 512,
            streamMode: .threadDefaultStream
        )
        #expect(config.streamMode == .threadDefaultStream)
    }

    @Test("tunedCacheLimits uses low-headroom profile under 24 GB")
    func tunedCacheLimitsLowHeadroom() {
        let tuned = RuntimeConfig.tunedCacheLimits(headroomBytes: 8 * 1024 * 1024 * 1024)
        #expect(tuned.maxKV == 8192)
        #expect(tuned.prefillStep == 1024)
    }

    @Test("snapshot sizes maxKV and prefillStep from remaining headroom")
    func snapshotUsesRemainingHeadroomForSizing() {
        let config = RuntimeConfig.snapshot(
            systemRAMBytes: 64 * 1024 * 1024 * 1024,
            modelWeightsBytes: 56 * 1024 * 1024 * 1024
        )

        #expect(config.maxKV == 8192)
        #expect(config.prefillStep == 1024)
    }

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

        let parameters = config.makeParameters(
            temperature: 0.4,
            maxTokens: 123,
            topK: 27,
            minP: 0.12,
            repetitionPenalty: 1.1
        )

        #expect(parameters.maxTokens == 123)
        #expect(parameters.maxKVSize == 8192)
        #expect(parameters.kvBits == 8)
        #expect(parameters.kvGroupSize == 64)
        #expect(parameters.quantizedKVStart == 256)
        #expect(parameters.temperature == 0.4)
        #expect(parameters.topP == 0.9)
        #expect(parameters.topK == 27)
        #expect(parameters.minP == 0.12)
        #expect(parameters.prefill.stepSize == 1024)
        #expect(parameters.repetitionPenalty == 1.1)
        #expect(parameters.enableCompiledBatchDecode)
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

    @Test("explicit runtime overrides take precedence over auto tuned values")
    func explicitOverridesTakePrecedence() async {
        let config = await RuntimeConfig.snapshot(
            modelWeightsBytes: 0,
            policy: .auto,
            overrides: .init(
                topP: 0.85,
                kvBits: 8,
                kvGroup: 128,
                quantStart: 1024,
                maxKV: 4096,
                prefillStep: 1536
            )
        )

        #expect(config.topP == 0.85)
        #expect(config.kvBits == 8)
        #expect(config.kvGroup == 128)
        #expect(config.quantStart == 1024)
        #expect(config.maxKV == 4096)
        #expect(config.prefillStep == 1536)
    }

    @Test("explicit kvBits nil does not override policy managed quantization")
    func nilKvBitsOverrideKeepsPolicyBehavior() async {
        let modelWeightsBytes = Int64(ProcessInfo.processInfo.physicalMemory) - (8 * 1024 * 1024 * 1024)
        let config = await RuntimeConfig.snapshot(
            modelWeightsBytes: modelWeightsBytes,
            policy: .auto,
            overrides: .init(kvBits: nil)
        )

        #expect(config.kvBits == 8)
        #expect(config.quantStart == 512)
    }

    @Test("makeParameters carries presence and frequency penalty")
    func makeParametersCarriesPenalties() {
        let config = RuntimeConfig(topP: 1.0, kvBits: nil, kvGroup: 64, quantStart: 0, maxKV: nil, prefillStep: 512)

        let parameters = config.makeParameters(
            temperature: 0.7,
            maxTokens: 100,
            presencePenalty: 0.6,
            frequencyPenalty: 0.4
        )

        #expect(parameters.presencePenalty == 0.6)
        #expect(parameters.frequencyPenalty == 0.4)
    }

    @Test("makeParameters can disable compiled batch decode")
    func makeParametersCanDisableCompiledBatchDecode() {
        let config = RuntimeConfig(topP: 1.0, kvBits: nil, kvGroup: 64, quantStart: 0, maxKV: nil, prefillStep: 512)

        let parameters = config.makeParameters(
            temperature: 0.7,
            maxTokens: 100,
            enableCompiledBatchDecode: false
        )

        #expect(parameters.enableCompiledBatchDecode == false)
    }

    @Test("explicit kvBits without quantStart uses zero quant start")
    func explicitKvBitsDefaultsQuantStartToZero() async {
        let config = await RuntimeConfig.snapshot(
            modelWeightsBytes: 0,
            policy: .auto,
            overrides: .init(kvBits: 8)
        )

        #expect(config.kvBits == 8)
        #expect(config.quantStart == 0)
    }
}
