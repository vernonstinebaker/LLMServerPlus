import Foundation
import MLX

public enum PrismHadamardWeightNamespace {
    public static let wrapperModuleKey = "inner"
    static let wrapperPrefix = "\(wrapperModuleKey)."
    static let textRoots: Set<String> = ["model.", "lm_head."]

    public static func isTextModelKey(_ strippedKey: String) -> Bool {
        textRoots.contains { strippedKey.hasPrefix($0) }
    }

    public static func stripCheckpointNamespace(_ weights: [String: MLXArray]) throws
        -> [String: MLXArray]
    {
        var stripped: [String: MLXArray] = [:]
        for (key, value) in weights {
            guard key.hasPrefix(PrismHadamardManifest.checkpointNamespace) else {
                continue
            }
            let short = String(key.dropFirst(PrismHadamardManifest.checkpointNamespace.count))
            if isTextModelKey(short) {
                stripped[short] = value
            }
        }
        guard !stripped.isEmpty else {
            throw PrismHadamardError.invalidManifest(
                "no \(PrismHadamardManifest.checkpointNamespace)* text tensors found"
            )
        }
        return stripped
    }

    public static func applyWrapperPrefix(_ weights: [String: MLXArray]) -> [String: MLXArray] {
        var prefixed: [String: MLXArray] = [:]
        for (key, value) in weights {
            prefixed[wrapperPrefix + key] = value
        }
        return prefixed
    }
}
