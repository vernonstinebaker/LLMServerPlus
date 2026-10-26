import Foundation
@testable import Inference
import MLX
import Testing

@Suite("PrismHadamardRotation")
struct PrismHadamardRotationTests {
    private func naiveNormalizedHadamard(n: Int) -> [Float] {
        var h = [Float](repeating: 1, count: n * n)
        func at(_ i: Int, _ j: Int) -> Int {
            i & j
        }
        for i in 0 ..< n {
            for j in 0 ..< n {
                h[i * n + j] = (at(i, j).nonzeroBitCount % 2 == 0) ? 1 : -1
            }
        }
        return h
    }

    @Test("forward matches the normalized Sylvester Hadamard matrix")
    func forwardMatchesNaiveMatrix() {
        let n = 512
        let h = naiveNormalizedHadamard(n: n)
        var x = [Float](repeating: 0, count: n)
        for i in 0 ..< n {
            x[i] = Float(sin(Double(i) * 0.7)) * 0.5
        }
        var expected = [Float](repeating: 0, count: n)
        for i in 0 ..< n {
            var acc: Float = 0
            for j in 0 ..< n {
                acc += h[i * n + j] * x[j]
            }
            expected[i] = acc / Float(n).squareRoot()
        }

        let signs = MLXArray.ones([n])
        let actual = PrismHadamardRotation.apply(
            MLXArray(x, [1, n]), block: n, signs: signs, inverse: false
        ).asType(.float32).asArray(Float.self)
        let diff = zip(actual, expected).map { abs($0 - $1) }.max() ?? 0
        #expect(diff < 2e-4)
    }

    @Test("forward then inverse restores the input")
    func roundTripRestores() {
        let block = 512
        let signs = MLXArray((0 ..< block).map { Float(($0 % 2 == 0) ? 1 : -1) })
        var x = [Float](repeating: 0, count: 2 * block)
        for i in 0 ..< 2 * block {
            x[i] = Float(cos(Double(i) * 1.3)) * 0.25
        }
        let input = MLXArray(x, [2, block])
        let forward = PrismHadamardRotation.apply(input, block: block, signs: signs, inverse: false)
        let restored = PrismHadamardRotation.apply(forward, block: block, signs: signs, inverse: true)
            .asType(.float32).asArray(Float.self)
        let diff = zip(restored, x).map { abs($0 - $1) }.max() ?? 0
        #expect(diff < 2e-4)
    }

    @Test("sign validation refuses non-±1 vectors and bad widths")
    func signValidation() throws {
        let width = 512
        let good = MLXArray((0 ..< width).map { Float(($0 % 3 == 0) ? -1 : 1) })
        try PrismHadamardRotation.validateSigns(good, width: width, block: 512)

        let badValues = MLXArray((0 ..< width).map { $0 == 7 ? Float(0.5) : Float(1) })
        #expect(throws: PrismHadamardError.self) {
            try PrismHadamardRotation.validateSigns(badValues, width: width, block: 512)
        }
        let shortSigns = MLXArray.ones([width - 1])
        #expect(throws: PrismHadamardError.self) {
            try PrismHadamardRotation.validateSigns(shortSigns, width: width, block: 512)
        }
        #expect(throws: PrismHadamardError.self) {
            try PrismHadamardRotation.validateSigns(good, width: width, block: 1024)
        }
    }
}
