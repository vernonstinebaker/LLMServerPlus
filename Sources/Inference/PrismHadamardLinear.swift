import Foundation
import MLX
import MLXNN

public final class PrismHadamardLinear: Linear, Quantized {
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
        super.init(weight: weight, bias: nil)
        freeze()
    }

    public var inputWidth: Int {
        let (_, packed) = weight.shape2
        return packed * 32 / bits
    }

    public override var shape: (Int, Int) {
        let (out, _) = weight.shape2
        return (out, inputWidth)
    }

    public override func callAsFunction(_ x: MLXArray) -> MLXArray {
        let rotated = PrismHadamardRotation.apply(x, block: block, signs: signs, inverse: false)
        return quantizedMM(
            rotated, weight, scales: scales, biases: biases, transpose: true,
            groupSize: groupSize, bits: bits, mode: mode
        )
    }
}
