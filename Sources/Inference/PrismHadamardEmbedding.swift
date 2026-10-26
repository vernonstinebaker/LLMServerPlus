import Foundation
import MLX
import MLXNN

public final class PrismHadamardEmbedding: Embedding, Quantized {
    public let groupSize = 128
    public let bits = 2
    public let mode = QuantizationMode.affine

    public let block: Int
    public let signs: MLXArray
    public let scales: MLXArray
    public let biases: MLXArray?

    public init(
        weight: MLXArray, scales: MLXArray, biases: MLXArray?,
        block: Int, signs: MLXArray
    ) {
        self.block = block
        self.signs = signs
        self.scales = scales
        self.biases = biases
        super.init(weight: weight)
        freeze()
    }

    public var embeddingWidth: Int {
        let (_, packed) = weight.shape2
        return packed * 32 / bits
    }

    public override var shape: (Int, Int) {
        let (rows, _) = weight.shape2
        return (rows, embeddingWidth)
    }

    public override func callAsFunction(_ x: MLXArray) -> MLXArray {
        let shape = x.shape
        let flat = x.reshaped([-1])
        let rows = dequantized(
            weight[flat], scales: scales[flat], biases: biases?[flat],
            groupSize: groupSize, bits: bits, mode: mode
        )
        let out = rows.reshaped(shape + [-1]).asType(.float16)
        return PrismHadamardRotation.apply(out, block: block, signs: signs, inverse: true)
    }
}
