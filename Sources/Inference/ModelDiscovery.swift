import Foundation
import LLMServerModels

public struct ModelDiscovery {
    private let fm: FileManager

    public init(fileManager: FileManager = .default) {
        fm = fileManager
    }

    public func scanModels(at rootPath: String) -> [ModelInfo] {
        let rootURL = URL(filePath: rootPath, directoryHint: .isDirectory)
        return scanModels(at: rootURL)
    }

    public func scanModels(at rootURL: URL) -> [ModelInfo] {
        guard fm.fileExists(atPath: rootURL.path) else { return [] }

        var models: [ModelInfo] = []

        guard
            let orgDirs = try? fm.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return [] }

        for orgDir in orgDirs {
            guard
                let repoDirs = try? fm.contentsOfDirectory(
                    at: orgDir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

            for repoDir in repoDirs where isValidModel(at: repoDir) {
                let orgName = orgDir.lastPathComponent
                let repoName = repoDir.lastPathComponent
                let id = "\(orgName)/\(repoName)"
                let size = directorySize(at: repoDir)

                models.append(ModelInfo(
                    id: id,
                    name: repoName,
                    path: repoDir.path,
                    sizeBytes: size,
                    format: .safetensors,
                    contextLength: contextLength(at: repoDir),
                    capabilities: capabilities(at: repoDir, modelID: id)
                ))
            }
        }

        return models.sorted { $0.id < $1.id }
    }

    public func isValidModel(at path: String) -> Bool {
        isValidModel(at: URL(filePath: path))
    }

    public func isValidModel(at url: URL) -> Bool {
        guard fm.fileExists(atPath: url.appendingPathComponent("config.json").path) else {
            return false
        }

        let tokenizerNames = ["tokenizer.json", "tokenizer.model", "spiece.model"]
        let hasTokenizer = tokenizerNames.contains { name in
            fm.fileExists(atPath: url.appendingPathComponent(name).path)
        }
        guard hasTokenizer else { return false }

        guard
            let contents = try? fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { return false }

        return contents.contains { $0.pathExtension == "safetensors" }
    }

    public func capabilities(at path: String, modelID: String? = nil) -> ModelCapabilities {
        capabilities(at: URL(filePath: path), modelID: modelID)
    }

    public func capabilities(at url: URL, modelID: String? = nil) -> ModelCapabilities {
        let config = jsonObject(at: url.appendingPathComponent("config.json"))
        let modelType = (config["model_type"] as? String)?.lowercased() ?? ""
        let architectures = (config["architectures"] as? [String] ?? []).map { $0.lowercased() }
        let id = (modelID ?? url.lastPathComponent).lowercased()

        let embeddings = isEmbeddingModel(modelType: modelType, architectures: architectures, id: id)
        let textGeneration = !embeddings
        let visionInput = textGeneration && isVisionModel(at: url)
        let chatTemplate = templateText(at: url).lowercased()
        let toolCalling = chatTemplate.contains("tool_call")
            || chatTemplate.contains("tools")
            || chatTemplate.contains("<function")
        let thinking = chatTemplate.contains("reasoning_content")
            || chatTemplate.contains("enable_thinking")
            || chatTemplate.contains("<think")
            || modelType.contains("qwen3")
        return ModelCapabilities(
            textGeneration: textGeneration,
            visionInput: visionInput,
            embeddings: embeddings,
            toolCalling: toolCalling,
            thinking: thinking,
            speculativeDecoding: textGeneration && !visionInput,
            kvQuantization: textGeneration,
            unsupportedReason: nil
        )
    }

    public func modelType(at url: URL) -> String {
        (jsonObject(at: url.appendingPathComponent("config.json"))["model_type"] as? String)?.lowercased() ?? ""
    }

    public func draftModelCandidates(for targetModelID: String, at rootPath: String) -> [String] {
        let parts = targetModelID.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return [] }
        let targetName = parts[1].lowercased()
        let candidateNames = knownDraftNames(for: targetName)
        return scanModels(at: rootPath)
            .filter { model in
                model.id.hasPrefix(parts[0] + "/") && candidateNames.contains(model.name.lowercased())
            }
            .map(\.id)
    }

    private func contextLength(at url: URL) -> Int64? {
        let config = jsonObject(at: url.appendingPathComponent("config.json"))
        let keys = ["max_position_embeddings", "sliding_window", "model_max_length", "max_sequence_length"]
        for key in keys {
            if let int = config[key] as? Int {
                return Int64(int)
            }
            if let number = config[key] as? NSNumber {
                return number.int64Value
            }
        }
        return nil
    }

    private func isEmbeddingModel(modelType: String, architectures: [String], id: String) -> Bool {
        modelType.contains("bert")
            || modelType.contains("embed")
            || id.contains("embed")
            || id.contains("bge")
            || id.contains("e5-")
            || architectures.contains { arch in
                arch.contains("bert") || arch.contains("embedding") || arch.contains("sentence")
            }
    }

    private func knownDraftNames(for targetName: String) -> Set<String> {
        var names: Set<String> = []
        for suffix in ["draft", "drafter", "dflash"] {
            names.insert("\(targetName)-\(suffix)")
            names.insert(targetName.replacingOccurrences(of: "-mlx-", with: "-\(suffix)-mlx-"))
        }
        return names
    }

    private func templateText(at url: URL) -> String {
        let tokenizerConfig = jsonObject(at: url.appendingPathComponent("tokenizer_config.json"))
        if let template = tokenizerConfig["chat_template"] as? String {
            return template
        }
        let tokenizer = jsonObject(at: url.appendingPathComponent("tokenizer.json"))
        return tokenizer["chat_template"] as? String ?? ""
    }

    private func jsonObject(at url: URL) -> [String: Any] {
        guard
            let data = try? Data(contentsOf: url),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else
        {
            return [:]
        }
        return object
    }

    private func directorySize(at url: URL) -> Int64 {
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var size: Int64 = 0
        while let fileURL = enumerator.nextObject() as? URL {
            if let fileSize = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                size += Int64(fileSize)
            }
        }
        return size
    }
}
