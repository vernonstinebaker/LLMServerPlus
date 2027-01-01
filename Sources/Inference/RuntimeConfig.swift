import Foundation
import LLMServerModels
import MLX
@preconcurrency import MLXLMCommon

public struct RuntimeConfig: Sendable {
    public let topP: Float
    public let kvBits: Int?
    public let kvGroup: Int
    public let quantStart: Int
    public let maxKV: Int?
    public let prefillStep: Int
    public let streamMode: MLXStreamMode

    public init(
        topP: Float,
        kvBits: Int?,
        kvGroup: Int,
        quantStart: Int,
        maxKV: Int?,
        prefillStep: Int,
        streamMode: MLXStreamMode = .scopedNewStream
    ) {
        self.topP = topP
        self.kvBits = kvBits
        self.kvGroup = kvGroup
        self.quantStart = quantStart
        self.maxKV = maxKV
        self.prefillStep = prefillStep
        self.streamMode = streamMode
    }

    public struct Overrides: Sendable {
        public let topP: Float?
        public let kvBits: Int?
        public let kvGroup: Int?
        public let quantStart: Int?
        public let maxKV: Int?
        public let prefillStep: Int?
        public let streamMode: MLXStreamMode?

        public init(
            topP: Float? = nil,
            kvBits: Int? = nil,
            kvGroup: Int? = nil,
            quantStart: Int? = nil,
            maxKV: Int? = nil,
            prefillStep: Int? = nil,
            streamMode: MLXStreamMode? = nil
        ) {
            self.topP = topP
            self.kvBits = kvBits
            self.kvGroup = kvGroup
            self.quantStart = quantStart
            self.maxKV = maxKV
            self.prefillStep = prefillStep
            self.streamMode = streamMode
        }

        public init(
            profile: RuntimeProfile,
            topP: Float? = nil,
            kvBits: Int? = nil,
            kvGroup: Int? = nil,
            quantStart: Int? = nil,
            maxKV: Int? = nil,
            prefillStep: Int? = nil,
            streamMode: MLXStreamMode? = nil
        ) {
            let profileOverrides = profile.overrides
            self.init(
                topP: topP,
                kvBits: kvBits ?? profileOverrides.kvBits,
                kvGroup: kvGroup,
                quantStart: quantStart,
                maxKV: maxKV ?? profileOverrides.maxKV,
                prefillStep: prefillStep ?? profileOverrides.prefillStep,
                streamMode: streamMode
            )
        }
    }

    public static func snapshot(
        modelWeightsBytes: Int64,
        policy: KVCachePolicy = .auto,
        overrides: Overrides = Overrides()
    ) async -> RuntimeConfig {
        snapshot(
            systemRAMBytes: Int64(ProcessInfo.processInfo.physicalMemory),
            modelWeightsBytes: modelWeightsBytes,
            policy: policy,
            overrides: overrides
        )
    }

    static func snapshot(
        systemRAMBytes: Int64,
        modelWeightsBytes: Int64,
        policy: KVCachePolicy = .auto,
        overrides: Overrides = Overrides()
    ) -> RuntimeConfig {
        let systemRAM = systemRAMBytes
        let headroom = systemRAM - modelWeightsBytes

        let kvBits: Int? = switch policy {
        case .int8:
            8
        case .disabled:
            nil
        case .auto:
            headroom < 16 * 1024 * 1024 * 1024 ? 8 : nil
        }

        let (maxKV, prefillStep) = tunedCacheLimits(headroomBytes: max(0, headroom))

        let resolvedKVBits = overrides.kvBits ?? kvBits
        let resolvedQuantStart: Int = if let quantStart = overrides.quantStart {
            quantStart
        } else if overrides.kvBits != nil {
            0
        } else {
            resolvedKVBits != nil ? 512 : 0
        }

        return RuntimeConfig(
            topP: overrides.topP ?? 1.0,
            kvBits: resolvedKVBits,
            kvGroup: overrides.kvGroup ?? 64,
            quantStart: resolvedQuantStart,
            maxKV: overrides.maxKV ?? maxKV,
            prefillStep: overrides.prefillStep ?? prefillStep,
            streamMode: overrides.streamMode ?? .scopedNewStream
        )
    }

    static func tunedCacheLimits(headroomBytes: Int64) -> (maxKV: Int?, prefillStep: Int) {
        let headroomGB = Double(headroomBytes) / (1024 * 1024 * 1024)

        return switch headroomGB {
        case ..<24:
            (8192, 1024)
        case 24 ..< 48:
            (16384, 2048)
        case 48 ..< 96:
            (32768, 4096)
        default:
            (65536, 4096)
        }
    }

    public func makeParameters(
        temperature: Float,
        maxTokens: Int,
        topP: Float? = nil,
        topK: Int? = nil,
        minP: Float? = nil,
        repetitionPenalty: Float? = nil,
        presencePenalty: Float? = nil,
        frequencyPenalty: Float? = nil,
        enableCompiledBatchDecode: Bool = true,
        enablePromptLookup: Bool = false
    ) -> MLXLMCommon.GenerateParameters {
        var p = MLXLMCommon.GenerateParameters(
            maxTokens: maxTokens,
            maxKVSize: maxKV,
            kvBits: kvBits,
            kvGroupSize: kvGroup,
            quantizedKVStart: quantStart,
            temperature: temperature,
            topP: topP ?? self.topP,
            topK: topK ?? 0,
            minP: minP ?? 0,
            repetitionPenalty: repetitionPenalty,
            repetitionContextSize: 20,
            presencePenalty: presencePenalty,
            frequencyPenalty: frequencyPenalty
        )
        p.prefill.stepSize = prefillStep
        p.enableCompiledBatchDecode = enableCompiledBatchDecode
        p.promptLookup = enablePromptLookup ? PromptLookupConfiguration() : nil
        return p
    }
}
