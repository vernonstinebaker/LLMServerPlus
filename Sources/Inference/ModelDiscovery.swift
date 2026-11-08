import Foundation
import LLMServerModels
import MLXEmbedders
import MLXLLM
@preconcurrency import MLXLMCommon
import MLXVLM
import ModelListing

public enum ModelScanDetail: Sendable {
    case listing
    case full
}

public struct ModelDiscovery {
    private let fm: FileManager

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

    public func isMTPDrafter(at url: URL) -> Bool {
        modelType(at: url) == "qwen3_5_mtp"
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

    public func capabilities(at path: String, modelID: String? = nil) -> ModelCapabilities {
        capabilities(at: URL(filePath: path), modelID: modelID)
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

        if modelType == "qwen3_5_mtp" {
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

    public func countModels(at rootURL: URL) -> Int {
        LocalModelListing(fileManager: fm).countModels(at: rootURL)
    }

    // MARK: - Validation

    private func validationReason(at url: URL, config: [String: Any]) -> String? {
        if !isConfigParseable(at: url.appendingPathComponent("config.json")) {
            return "config.json is not valid JSON"
        }

        if let shardReason = shardValidationReason(at: url) {
            return shardReason
        }

        if !hasNonZeroWeights(at: url) {
            return "Safetensors weights are empty or missing"
        }

        if let typeReason = modelTypeValidationReason(at: url, config: config) {
            return typeReason
        }

        return nil
    }

    private func isConfigParseable(at url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url) else { return false }
        return (try? JSONSerialization.jsonObject(with: data)) != nil
    }

    private func shardValidationReason(at url: URL) -> String? {
        let indexURL = url.appendingPathComponent("model.safetensors.index.json")
        guard fm.fileExists(atPath: indexURL.path) else { return nil }

        guard
            let data = try? Data(contentsOf: indexURL),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let weightMap = object["weight_map"] as? [String: String] else
        {
            return "model.safetensors.index.json is not valid JSON"
        }

        let shardNames = Set(weightMap.values)
        for shardName in shardNames.sorted() where !fm.fileExists(atPath: url.appendingPathComponent(shardName).path) {
            return "Missing shard: \(shardName)"
        }
        return nil
    }

    private func hasNonZeroWeights(at url: URL) -> Bool {
        guard
            let contents = try? fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { return false }

        for fileURL in contents where fileURL.pathExtension == "safetensors" {
            if
                let resolved = try? fileURL.resolvingSymlinksInPath(),
                let attrs = try? fm.attributesOfItem(atPath: resolved.path),
                let size = attrs[.size] as? NSNumber,
                size.int64Value > 0
            {
                return true
            }
        }
        return false
    }

    private func modelTypeValidationReason(at url: URL, config: [String: Any]) -> String? {
        guard let rawType = config["model_type"] as? String else { return nil }
        let modelType = rawType.lowercased()

        let isVLM = isVisionModel(at: url)
        let isEmbedding = isEmbeddingModel(
            modelType: modelType,
            architectures: (config["architectures"] as? [String] ?? []).map { $0.lowercased() },
            id: url.lastPathComponent.lowercased()
        )

        let knownTypes: Set<String> = knownLLMTypes
            .union(knownVLMTypes)
            .union(knownEmbedderTypes)

        if !knownTypes.contains(modelType) {
            return "Unsupported model type: \(modelType)"
        }
        return nil
    }

    // MARK: - Metadata helpers

    private func mtpLayerCount(in config: [String: Any]) -> Int {
        if let count = intValue(config["mtp_num_hidden_layers"]) {
            return max(0, count)
        }
        if
            let text = config["text_config"] as? [String: Any],
            let count = intValue(text["mtp_num_hidden_layers"])
        {
            return max(0, count)
        }
        return 0
    }

    private func mtpWeightsMissing(at url: URL) -> Bool {
        let indexURL = url.appendingPathComponent("model.safetensors.index.json")
        guard
            let data = try? Data(contentsOf: indexURL),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let weightMap = object["weight_map"] as? [String: String] else
        {
            return false
        }
        return !weightMap.keys.contains { key in
            key == "mtp" || key.hasPrefix("mtp.") || key.contains(".mtp.")
        }
    }

    private func intValue(_ value: Any?) -> Int? {
        if let count = value as? Int {
            return count
        }
        if let count = value as? NSNumber {
            return count.intValue
        }
        return nil
    }

    private func quantizationBits(from config: [String: Any]) -> Int? {
        if
            let quant = config["quantization"] as? [String: Any],
            let bits = quant["bits"] as? Int
        {
            return bits
        }
        if
            let quant = config["quantization"] as? [String: Any],
            let bits = quant["bits"] as? NSNumber
        {
            return bits.intValue
        }
        return nil
    }

    private func modificationDate(at url: URL) -> Date? {
        if
            let attrs = try? fm.attributesOfItem(atPath: url.path),
            let date = attrs[.modificationDate] as? Date
        {
            return date
        }
        return nil
    }

    // MARK: - Private helpers

    private func contextLength(from config: [String: Any]) -> Int64? {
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

    private func contextLength(at url: URL) -> Int64? {
        contextLength(from: jsonObject(at: url.appendingPathComponent("config.json")))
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

    private static let knownQuants = ["4bit", "8bit", "bf16", "mxfp8", "nvfp4", "mxfp4"]

    private func knownDraftNames(for targetName: String) -> Set<String> {
        var names: Set<String> = []
        for suffix in ["draft", "drafter", "dflash"] {
            names.insert("\(targetName)-\(suffix)")
            let mlxReplaced = targetName.replacingOccurrences(of: "-mlx-", with: "-\(suffix)-mlx-")
            if mlxReplaced != targetName {
                names.insert(mlxReplaced)
            }
        }
        if let stem = mtpStem(for: targetName) {
            for quant in Self.knownQuants {
                names.insert("\(stem)-mtp-\(quant)")
            }
        }
        return names
    }

    private func mtpStem(for targetName: String) -> String? {
        for quant in Self.knownQuants {
            let suffix = "-\(quant)"
            guard targetName.hasSuffix(suffix) else { continue }
            return String(targetName.dropLast(suffix.count))
        }
        return nil
    }

    private func draftCandidateRank(name: String, targetName: String) -> Int {
        let lower = name.lowercased()
        if lower.hasSuffix("-mtp-bf16") {
            return 0
        }
        if let stem = mtpStem(for: targetName) {
            for quant in Self.knownQuants where targetName.hasSuffix("-\(quant)") {
                if lower == "\(stem)-mtp-\(quant)" {
                    return 1
                }
            }
            if lower.contains("-mtp-") {
                return 2
            }
        }
        return 3
    }

    private func isVisionModelType(modelType: String, architectures: [String], config: [String: Any]) -> Bool {
        if knownVLMTypes.contains(modelType) {
            return true
        }
        if config["vision_config"] != nil {
            return true
        }
        if config["image_token_id"] != nil || config["video_token_id"] != nil {
            return true
        }
        return architectures.contains { arch in
            arch.contains("conditionalgeneration")
                || arch.contains("vision")
                || arch.contains("vlm")
        }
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
        guard
            let contents = try? fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { return 0 }

        var size: Int64 = 0
        for fileURL in contents where fileURL.pathExtension == "safetensors" {
            let resolvedURL = fileURL.resolvingSymlinksInPath()
            if
                let values = try? resolvedURL.resourceValues(forKeys: [.fileSizeKey]),
                let fileSize = values.fileSize
            {
                size += Int64(fileSize)
            }
        }
        return size
    }
}

// MARK: - Known model types (mirrors vMLX registries)

private let knownLLMTypes: Set<String> = [
    "mistral", "mixtral", "llama", "phi", "phi3", "phimoe",
    "gemma", "gemma2", "gemma3", "gemma3_text", "gemma3n",
    "gemma4", "gemma4_unified", "gemma4_text",
    "qwen2", "qwen3", "qwen3_moe", "qwen3_next",
    "qwen3_5", "qwen3_5_moe", "qwen3_5_text", "qwen3_5_mtp",
    "nanbeige", "minicpm", "starcoder2", "cohere", "openelm",
    "internlm2", "deepseek_v2", "deepseek_v3",
    "granite", "granitemoehybrid",
    "mimo", "mimo_v2_flash", "minimax",
    "glm4", "glm4_moe", "glm4_moe_lite",
    "acereason", "falcon_h1", "bitnet", "smollm3",
    "ernie4_5", "lfm2", "baichuan_m1", "exaone4",
    "gpt_oss", "lille-130m", "olmoe", "olmo2", "olmo3",
    "bailing_moe", "lfm2_moe", "nanochat",
    "nemotron_h", "afmoe", "jamba", "mamba2",
    "mistral3", "apertus", "hunyuan_v1_dense",
    "nemotron_labs_diffusion",
    "flint"
]

private let knownVLMTypes: Set<String> = [
    "paligemma", "qwen2_vl", "qwen2_5_vl", "qwen3_vl", "qwen3_vl_moe",
    "qwen3_5", "qwen3_5_moe",
    "idefics3", "gemma3", "gemma4", "gemma4_unified",
    "smolvlm", "fastvlm", "llava_qwen2",
    "pixtral", "mistral3", "lfm2_vl", "lfm2-vl",
    "glm_ocr", "muse_glimmer"
]

private let knownEmbedderTypes: Set<String> = [
    "bert", "roberta", "xlm-roberta", "distilbert",
    "nomic_bert", "qwen3", "lfm2",
    "gemma3", "gemma3_text", "gemma3n"
]
