import Foundation
import MLX

public enum PrismHadamardRotation {
    public static func validateSigns(_ signs: MLXArray, width: Int, block: Int) throws {
        guard signs.count == width else {
            throw PrismHadamardError.invalidManifest(
                "sign vector length \(signs.count) does not match activation width \(width)"
            )
        }
        guard width % block == 0 else {
            throw PrismHadamardError.invalidManifest(
                "Hadamard block \(block) does not divide activation width \(width)"
            )
        }
        let valid = ((signs .== 1) .|| (signs .== -1)).all().item(Bool.self)
        guard valid else {
            throw PrismHadamardError.invalidManifest("sign vector contains values other than ±1")
        }
    }

    public static func apply(_ x: MLXArray, block: Int, signs: MLXArray, inverse: Bool)
        -> MLXArray
    {
        // `v = signs * v`, never `v *= signs`: compound assignment mutates the
        // array in place, which corrupts a pending lazy hadamard graph.
        var v = x.asType(.float32)
        if !inverse {
            v = signs * v
        }
        v = hadamardTransform(v.reshaped([-1, block]), scale: 1 / Float(block).squareRoot())
            .reshaped(v.shape)
        if inverse {
            v = signs * v
        }
        return v.asType(x.dtype)
    }
}
