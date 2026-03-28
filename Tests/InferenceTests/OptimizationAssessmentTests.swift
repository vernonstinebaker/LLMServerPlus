import Foundation
import Testing
import Inference

@Suite("Optimization Assessment Tests")
struct OptimizationAssessmentTests {
    @Test("stream accumulator already uses incremental decode context")
    func streamAccumulatorAlreadyUsesIncrementalDecodeContext() throws {
        let source = try String(contentsOfFile: "/Volumes/EnvoyUltra/Programming/Swift/llmserverplus/Sources/Inference/StreamAccumulator.swift", encoding: .utf8)
        #expect(source.contains("decodeContextIds"))
        #expect(source.contains("decodeContextSize = 8"))
        #expect(source.contains("contextWithNew = decodeContextIds + [tokenId]"))
    }

    @Test("runtime config already uses scaled prefill defaults")
    func runtimeConfigAlreadyUsesScaledPrefillDefaults() throws {
        let source = try String(contentsOfFile: "/Volumes/EnvoyUltra/Programming/Swift/llmserverplus/Sources/Inference/RuntimeConfig.swift", encoding: .utf8)
        #expect(source.contains("case ..<24: (maxKV, prefillStep) = (8192, 1024)"))
        #expect(source.contains("case 24..<48: (maxKV, prefillStep) = (16384, 2048)"))
        #expect(source.contains("case 48..<96: (maxKV, prefillStep) = (32768, 4096)"))
    }
}
