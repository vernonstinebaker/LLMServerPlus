import Foundation
import LLMServerModels
import MLX
import MLXLLM
@preconcurrency import MLXLMCommon

public struct RuntimeConfig: Sendable {
    public let topP: Float
    public let kvBits: Int?
    public let kvGroup: Int
    public let quantStart: Int
    public let maxKV: Int?
    public let prefillStep: Int

    public init(topP: Float, kvBits: Int?, kvGroup: Int, quantStart: Int, maxKV: Int?, prefillStep: Int) {
        self.topP = topP
        self.kvBits = kvBits
        self.kvGroup = kvGroup
        self.quantStart = quantStart
        self.maxKV = maxKV
        self.prefillStep = prefillStep
    }

    public static func snapshot(modelWeightsBytes: Int64, policy: KVCachePolicy = .auto) async -> RuntimeConfig {
        let systemRAM = Int64(ProcessInfo.processInfo.physicalMemory)
        let headroom = systemRAM - modelWeightsBytes

        let kvBits: Int? = switch policy {
        case .int8:
            8
        case .disabled:
            nil
        case .auto:
            headroom < 16 * 1024 * 1024 * 1024 ? 8 : nil
        }

        let (maxKV, prefillStep): (Int?, Int)
        let ramGB = Double(systemRAM) / (1024 * 1024 * 1024)

        switch ramGB {
        case ..<24: (maxKV, prefillStep) = (8192, 1024)
        case 24 ..< 48: (maxKV, prefillStep) = (16384, 2048)
        case 48 ..< 96: (maxKV, prefillStep) = (32768, 4096)
        default: (maxKV, prefillStep) = (65536, 4096)
        }

        return RuntimeConfig(
            topP: 1.0,
            kvBits: kvBits,
            kvGroup: 64,
            quantStart: kvBits != nil ? 512 : 0,
            maxKV: maxKV,
            prefillStep: prefillStep
        )
    }

    public func makeParameters(
        temperature: Float,
        maxTokens: Int,
        topP: Float? = nil,
        repetitionPenalty: Float? = nil
    ) -> MLXLMCommon.GenerateParameters {
        var p = MLXLMCommon.GenerateParameters(
            maxTokens: maxTokens,
            maxKVSize: maxKV,
            kvBits: kvBits,
            kvGroupSize: kvGroup,
            quantizedKVStart: quantStart,
            temperature: temperature,
            topP: topP ?? self.topP,
            repetitionPenalty: repetitionPenalty,
            repetitionContextSize: 20
        )
        p.prefillStepSize = prefillStep
        return p
    }
}
