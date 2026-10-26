import Foundation
import MLX
import MLXLLM
@preconcurrency import MLXLMCommon
import MLXNN
import MLXVLM

public enum StandaloneMTPDrafterLoader {
    static func loadContainer(from drafterDirectory: URL, targetDirectory: URL) throws -> MTPDrafterContainer {
        let configData = try Data(contentsOf: drafterDirectory.appendingPathComponent("config.json"))
        let baseConfig = try JSONDecoder.json5().decode(BaseConfiguration.self, from: configData)
        let model = try makeDrafter(configData: configData, targetDirectory: targetDirectory)
        try loadPrefixedWeights(
            from: drafterDirectory,
            into: model,
            perLayerQuantization: baseConfig.perLayerQuantization
        )
        let configuration = ModelConfiguration(
            directory: drafterDirectory,
            tokenizerSource: nil,
            defaultPrompt: ""
        )
        return MTPDrafterContainer(
            context: MTPDrafterContext(configuration: configuration, model: model)
        )
    }

    public static func prefixedKeys(_ keys: [String]) -> [String] {
        if keys.contains(where: { $0 == "mtp" || $0.hasPrefix("mtp.") }) {
            return keys
        }
        return keys.map { "mtp.\($0)" }
    }

    private static func makeDrafter(
        configData: Data,
        targetDirectory: URL
    ) throws -> any MTPDrafterModel {
        if isVisionModel(at: targetDirectory) {
            let sidecar = try JSONDecoder.json5().decode(MTPSidecarFile.self, from: configData)
            return Qwen35VLMNextNDraftModel(sidecar.textConfig, preconvertedNorms: true)
        }
        let config = try JSONDecoder.json5().decode(MLXLLM.Qwen35Configuration.self, from: configData)
        return Qwen35MTPDraftModel(config, preconvertedNorms: true)
    }

    private static func loadPrefixedWeights(
        from directory: URL,
        into model: any MTPDrafterModel,
        perLayerQuantization: BaseConfiguration.PerLayerQuantization?
    ) throws {
        var weights: [String: MLXArray] = [:]
        var metadata: [String: String] = [:]
        for url in try weightURLs(in: directory) {
            let (fileWeights, fileMetadata) = try loadArraysAndMetadata(url: url)
            for (key, value) in fileWeights {
                weights[key] = value
            }
            if metadata.isEmpty {
                metadata = fileMetadata
            }
        }
        weights = prefixedWeights(weights)
        weights = try model.sanitize(weights: weights, metadata: metadata)
        if let perLayerQuantization {
            quantize(model: model) { path, _ in
                guard weights["\(path).scales"] != nil else { return nil }
                return perLayerQuantization.quantization(layer: path)?.asTuple
            }
        }
        try model.update(parameters: ModuleParameters.unflattened(weights), verify: [.all])
        eval(model)
    }

    private static func prefixedWeights(_ weights: [String: MLXArray]) -> [String: MLXArray] {
        if weights.keys.contains(where: { $0 == "mtp" || $0.hasPrefix("mtp.") }) {
            return weights
        }
        return Dictionary(uniqueKeysWithValues: weights.map { ("mtp.\($0.key)", $0.value) })
    }

    private static func weightURLs(in directory: URL) throws -> [URL] {
        let indexURL = directory.appendingPathComponent("model.safetensors.index.json")
        if FileManager.default.fileExists(atPath: indexURL.path) {
            let data = try Data(contentsOf: indexURL)
            let index = try JSONDecoder().decode(SafetensorsIndex.self, from: data)
            return Set(index.weightMap.values)
                .sorted()
                .map { directory.appendingPathComponent($0) }
        }
        return try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension == "safetensors" }
    }
}

private struct MTPSidecarFile: Decodable {
    let textConfig: MLXVLM.Qwen35Configuration.TextConfiguration

    enum CodingKeys: String, CodingKey {
        case textConfig = "text_config"
    }
}

private struct SafetensorsIndex: Decodable {
    let weightMap: [String: String]

    enum CodingKeys: String, CodingKey {
        case weightMap = "weight_map"
    }
}
