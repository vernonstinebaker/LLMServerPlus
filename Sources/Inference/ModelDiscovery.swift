import Foundation
import LLMServerModels
@preconcurrency import MLXLMCommon

public enum ModelScanDetail: Sendable {
    case listing
    case full
}

public struct ModelDiscovery {
    let fm: FileManager

    public init(fileManager: FileManager = .default) {
        fm = fileManager
    }

    public func scanModels(at rootPath: String, detail: ModelScanDetail = .listing) -> [ModelInfo] {
        scanModels(at: URL(filePath: rootPath, directoryHint: .isDirectory), detail: detail)
    }

    public func scanModels(at rootURL: URL, detail: ModelScanDetail = .listing) -> [ModelInfo] {
        let listing = LocalModelListing(fileManager: fm)
        let entries = listing.listingEntries(at: rootURL)

        var models: [ModelInfo] = []
        for entry in entries {
            let repoDir = URL(fileURLWithPath: entry.path)
            let id = entry.id
            let repoName = entry.name
            let size = entry.sizeBytes
            let config = jsonObject(at: repoDir.appendingPathComponent("config.json"))
            let quantBits = quantizationBits(from: config)
            let modDate = modificationDate(at: repoDir)

            var caps = capabilities(
                at: repoDir,
                modelID: id,
                config: config,
                includeTemplateHints: detail == .full
            )
            if detail == .full, caps.unsupportedReason == nil {
                caps.unsupportedReason = validationReason(at: repoDir, config: config)
            }

            let memoryFit = MemoryFitEstimate.estimate(
                modelWeightsBytes: size,
                quantizationBits: quantBits,
                availableMemoryBytes: Int64(ProcessInfo.processInfo.physicalMemory),
                wiredLimitBytes: nil
            )

            models.append(ModelInfo(
                id: id,
                name: repoName,
                path: repoDir.path,
                sizeBytes: size,
                format: .safetensors,
                contextLength: contextLength(from: config),
                capabilities: caps,
                quantizationBits: quantBits,
                modificationDate: modDate,
                memoryFit: memoryFit
            ))
        }

        return models.sorted { $0.id < $1.id }
    }

    public func isValidModel(at path: String) -> Bool {
        LocalModelListing(fileManager: fm).isValidModel(at: path)
    }

    public func isValidModel(at url: URL) -> Bool {
        LocalModelListing(fileManager: fm).isValidModel(at: url)
    }

    public func isDFlashDrafter(at url: URL) -> Bool {
        jsonObject(at: url.appendingPathComponent("config.json"))["dflash_config"] != nil
    }

    private static let mtpDrafterModelTypes: Set<String> = ["qwen3_5_mtp", "qwen3_8_mtp"]

    public func isMTPDrafter(at url: URL) -> Bool {
        Self.mtpDrafterModelTypes.contains(modelType(at: url))
    }

    /// Whether this checkpoint is a speculative-decoding drafter rather than
    /// a chat model: MTP sidecars (`model_type: *_mtp`) and DFlash drafters
    /// (`dflash_config`, or a `*DraftModel` architecture declaration).
    ///
    /// Deliberately NOT applied inside `scanModels`: the speculative-decoding
    /// resolver discovers drafters from the same listing. Callers presenting
    /// models to clients (`listModels`) apply it at that boundary.
    public func isDrafterSidecar(at url: URL, config: [String: Any]? = nil) -> Bool {
        let parsed = config ?? jsonObject(at: url.appendingPathComponent("config.json"))
        if parsed["dflash_config"] != nil {
            return true
        }
        let modelType = (parsed["model_type"] as? String)?.lowercased() ?? ""
        if modelType.hasSuffix("_mtp") {
            return true
        }
        let architectures = (parsed["architectures"] as? [String] ?? []).map { $0.lowercased() }
        return architectures.contains { $0.contains("draft") }
    }

    public func capabilities(
        at url: URL,
        modelID: String? = nil,
        config: [String: Any]? = nil,
        includeTemplateHints: Bool = true
    ) -> ModelCapabilities {
        let config = config ?? jsonObject(at: url.appendingPathComponent("config.json"))
        let modelType = (config["model_type"] as? String)?.lowercased() ?? ""
        let architectures = (config["architectures"] as? [String] ?? []).map { $0.lowercased() }
        let id = (modelID ?? url.lastPathComponent).lowercased()

        if Self.mtpDrafterModelTypes.contains(modelType) {
            return ModelCapabilities(
                textGeneration: false,
                visionInput: false,
                embeddings: false,
                toolCalling: false,
                thinking: false,
                speculativeDecoding: true,
                kvQuantization: false,
                unsupportedReason: nil
            )
        }

        let embeddings = isEmbeddingModel(modelType: modelType, architectures: architectures, id: id)
        let textGeneration = !embeddings
        let visionInput: Bool = if includeTemplateHints {
            textGeneration && isVisionModel(at: url)
        } else {
            textGeneration && isVisionModelType(
                modelType: modelType,
                architectures: architectures,
                config: config
            )
        }
        let toolCalling: Bool
        let thinking: Bool
        if includeTemplateHints {
            // Dialect resolution (tool_parser_type, then chat-template
            // signature) decides tool support; substring guesses are gone.
            toolCalling = ToolCallFormat.resolved(forTokenizerDirectory: url) != nil
            let chatTemplate = templateText(at: url).lowercased()
            thinking = chatTemplate.contains("reasoning_content")
                || chatTemplate.contains("enable_thinking")
                || chatTemplate.contains("<think")
                || modelType.contains("qwen3")
        } else {
            toolCalling = false
            thinking = modelType.contains("qwen3") || modelType.contains("reason")
        }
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

    public func mtpHiddenLayerCount(at url: URL) -> Int {
        let config = jsonObject(at: url.appendingPathComponent("config.json"))
        let declared = mtpLayerCount(in: config)
        guard declared > 0 else { return 0 }
        if mtpWeightsMissing(at: url) {
            return 0
        }
        return declared
    }

    public func draftModelCandidates(
        for targetModelID: String,
        at rootPath: String,
        listing: [ModelInfo]? = nil
    ) -> [String] {
        let parts = targetModelID.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return [] }
        let targetName = parts[1].lowercased()
        let candidateNames = knownDraftNames(for: targetName)
        let models = listing ?? scanModels(at: rootPath)
        return models
            .filter { model in
                model.id.hasPrefix(parts[0] + "/") && candidateNames.contains(model.name.lowercased())
            }
            .sorted { lhs, rhs in
                let left = draftCandidateRank(name: lhs.name, targetName: targetName)
                let right = draftCandidateRank(name: rhs.name, targetName: targetName)
                if left != right {
                    return left < right
                }
                return lhs.id < rhs.id
            }
            .map(\.id)
    }

    public func countModels(at rootPath: String) -> Int {
        LocalModelListing(fileManager: fm).countModels(at: rootPath)
    }
}
