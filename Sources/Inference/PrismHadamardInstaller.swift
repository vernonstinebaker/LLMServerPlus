import Foundation
import MLX
import MLXNN

public enum PrismHadamardInstaller {
    public static func installRotatedModules(
        into root: Module, weights: [String: MLXArray], manifest: PrismHadamardManifest
    ) throws {
        var updates: [(String, Module)] = []
        for record in manifest.modules {
            let signsKey = record.path + ".signs"
            guard let signs = weights[signsKey] else {
                throw PrismHadamardError.invalidManifest("missing tensor \(signsKey)")
            }
            guard
                let weight = weights[record.path + ".weight"],
                let scales = weights[record.path + ".scales"],
                let biases = weights[record.path + ".biases"] else
            {
                throw PrismHadamardError.invalidManifest(
                    "missing packed tensors for \(record.path)"
                )
            }
            let width = scales.shape2.1 * 128
            if record.block > 0 {
                try PrismHadamardRotation.validateSigns(signs, width: width, block: record.block)
            }
            let module: Module = record.embedding
                ? PrismHadamardEmbedding(
                    weight: weight, scales: scales, biases: biases,
                    block: record.block, signs: signs
                )
                : PrismHadamardLinear(
                    weight: weight, scales: scales, biases: biases,
                    block: record.block, signs: signs
                )
            updates.append((record.path, module))
        }
        root.update(modules: ModuleChildren.unflattened(updates))
    }
}
