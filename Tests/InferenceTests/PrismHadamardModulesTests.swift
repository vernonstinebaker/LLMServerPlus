import Foundation
@testable import Inference
import MLX
import MLXNN
import Testing

private final class StubMLP: Module {
    @ModuleInfo(key: "up_proj")
    var up = Linear(512, 128)
}

private final class StubLayer: Module {
    @ModuleInfo(key: "mlp")
    var mlp = StubMLP()
}

private final class StubInner: Module {
    @ModuleInfo(key: "layers")
    var layers: [StubLayer] = [StubLayer()]
}

private final class StubModel: Module {
    @ModuleInfo(key: "model")
    var model = StubInner()
}

@Suite("PrismHadamardModules")
struct PrismHadamardModulesTests {
    private func packedLinearTensors() -> (weight: MLXArray, scales: MLXArray, biases: MLXArray) {
        let dense = MLXRandom.uniform(low: -0.05, high: 0.05, [128, 512]).asType(.float16)
        let (packed, scales, biasesOptional) = MLX.quantized(dense, groupSize: 128, bits: 2)
        guard let biases = biasesOptional else {
            fatalError("affine quantization always returns biases")
        }
        return (packed, scales, biases)
    }

    private func signVector(_ width: Int) -> MLXArray {
        MLXArray((0 ..< width).map { Float(($0 % 2 == 0) ? 1 : -1) })
    }

    @Test("rotated linear matches the dense dequantized reference")
    func rotatedLinearMatchesDenseReference() {
        let (weight, scales, biases) = packedLinearTensors()
        let signs = signVector(512)
        let layer = PrismHadamardLinear(
            weight: weight, scales: scales, biases: biases, block: 512, signs: signs
        )

        var x = [Float](repeating: 0, count: 512)
        for i in 0 ..< 512 {
            x[i] = Float(sin(Double(i) * 0.31)) * 0.5
        }
        let input = MLXArray(x, [1, 512]).asType(.float16)
        let output = layer(input)
        MLX.eval(output)

        let dense = dequantized(
            weight, scales: scales, biases: biases, groupSize: 128, bits: 2
        )
        let rotated = PrismHadamardRotation.apply(
            input.asType(.float32), block: 512, signs: signs, inverse: false
        ).asType(.float16)
        let reference = rotated.matmul(dense.T)
        MLX.eval(reference)

        let actual = output.asType(.float32).asArray(Float.self)
        let expected = reference.asType(.float32).asArray(Float.self)
        let diff = zip(actual, expected).map { abs($0 - $1) }.max() ?? 0
        #expect(actual.count == 128)
        #expect(diff < 0.05)
    }

    @Test("rotated embedding matches the dense dequantized reference")
    func rotatedEmbeddingMatchesDenseReference() {
        let dense = MLXRandom.uniform(low: -0.05, high: 0.05, [8, 512]).asType(.float16)
        let (weight, scales, biasesOptional) = MLX.quantized(dense, groupSize: 128, bits: 2)
        guard let biases = biasesOptional else {
            fatalError("affine quantization always returns biases")
        }
        let signs = signVector(512)
        let layer = PrismHadamardEmbedding(
            weight: weight, scales: scales, biases: biases, block: 512, signs: signs
        )

        let tokens = MLXArray([Int32(0), Int32(3), Int32(7)], [1, 3])
        let output = layer(tokens)
        MLX.eval(output)

        let denseRows = dequantized(
            weight, scales: scales, biases: biases, groupSize: 128, bits: 2
        )
        MLX.eval(denseRows)
        var expected: [Float] = []
        for token in [Int32(0), Int32(3), Int32(7)] {
            let rotated = PrismHadamardRotation.apply(
                denseRows[MLXArray(token)].asType(.float32), block: 512, signs: signs,
                inverse: true
            ).asType(.float16).asArray(Float.self)
            expected += rotated
        }
        let actual = output.asType(.float32).asArray(Float.self)
        let diff = zip(actual, expected).map { abs($0 - $1) }.max() ?? 0
        #expect(actual.count == 3 * 512)
        #expect(diff < 0.05)
    }

    @Test("installer swaps manifest modules and refuses missing tensors")
    func installerSwapsAndRefuses() throws {
        let moduleJSON =
            "[{\"path\":\"model.layers.0.mlp.up_proj\",\"block\":512,\"embedding\":false,\"dtype\":\"float16\"}]"
        var manifestJSON =
            "{\"model_type\":\"prism_hadamard_qwen35\",\"base_model_type\":\"qwen3_5\","
        manifestJSON += "\"modules\":\(moduleJSON),\"text_config\":{\"model_type\":\"qwen3_5_text\"}}"
        let manifest = try PrismHadamardManifest(configData: Data(manifestJSON.utf8))
        let model = StubModel()
        let (weight, scales, biases) = packedLinearTensors()
        let path = "model.layers.0.mlp.up_proj"
        var weights: [String: MLXArray] = [
            path + ".weight": weight,
            path + ".scales": scales,
            path + ".biases": biases,
            path + ".signs": signVector(512)
        ]

        try PrismHadamardInstaller.installRotatedModules(
            into: model, weights: weights, manifest: manifest
        )

        let leaves = model.leafModules().flattened()
        let swapped = leaves.first { $0.0 == path }
        #expect(swapped?.1 is PrismHadamardLinear)

        weights.removeValue(forKey: path + ".signs")
        #expect(throws: PrismHadamardError.self) {
            try PrismHadamardInstaller.installRotatedModules(
                into: StubModel(), weights: weights, manifest: manifest
            )
        }
    }
}
