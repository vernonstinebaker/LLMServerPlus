import Foundation
#if DEBUG || ENABLE_TESTING
    import MLXVLM
#endif

extension ModelDiscovery {
    func validationReason(at url: URL, config: [String: Any]) -> String? {
        if !isConfigParseable(at: url.appendingPathComponent("config.json")) {
            return "config.json is not valid JSON"
        }
        if let shardReason = shardValidationReason(at: url) {
            return shardReason
        }
        if !hasNonZeroWeights(at: url) {
            return "Safetensors weights are empty or missing"
        }
        return modelTypeValidationReason(config: config)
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
        for shardName in Set(weightMap.values).sorted()
            where !fm.fileExists(atPath: url.appendingPathComponent(shardName).path)
        {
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
            let resolved = fileURL.resolvingSymlinksInPath()
            if
                let attrs = try? fm.attributesOfItem(atPath: resolved.path),
                let size = attrs[.size] as? NSNumber,
                size.int64Value > 0
            {
                return true
            }
        }
        return false
    }

    private func modelTypeValidationReason(config: [String: Any]) -> String? {
        guard let rawType = config["model_type"] as? String else { return nil }
        let modelType = rawType.lowercased()
        let knownTypes = knownLLMTypes.union(knownVLMTypes).union(knownEmbedderTypes)
        return knownTypes.contains(modelType) ? nil : "Unsupported model type: \(modelType)"
    }

    func mtpLayerCount(in config: [String: Any]) -> Int {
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

    func mtpWeightsMissing(at url: URL) -> Bool {
        let indexURL = url.appendingPathComponent("model.safetensors.index.json")
        guard
            let data = try? Data(contentsOf: indexURL),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let weightMap = object["weight_map"] as? [String: String] else { return false }
        return !weightMap.keys.contains { $0 == "mtp" || $0.hasPrefix("mtp.") || $0.contains(".mtp.") }
    }

    func intValue(_ value: Any?) -> Int? {
        (value as? Int) ?? (value as? NSNumber)?.intValue
    }

    func quantizationBits(from config: [String: Any]) -> Int? {
        guard let quant = config["quantization"] as? [String: Any] else { return nil }
        return intValue(quant["bits"])
    }

    func modificationDate(at url: URL) -> Date? {
        (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    func contextLength(from config: [String: Any]) -> Int64? {
        for key in ["max_position_embeddings", "sliding_window", "model_max_length", "max_sequence_length"] {
            if let value = config[key] as? Int { return Int64(value) }
            if let value = config[key] as? NSNumber { return value.int64Value }
        }
        return nil
    }

    func isEmbeddingModel(modelType: String, architectures: [String], id: String) -> Bool {
        modelType.contains("bert")
            || modelType.contains("embed")
            || id.contains("embed")
            || id.contains("bge")
            || id.contains("e5-")
            || architectures.contains { $0.contains("bert") || $0.contains("embedding") || $0.contains("sentence") }
    }

    private static let knownQuants = ["4bit", "8bit", "bf16", "mxfp8", "nvfp4", "mxfp4"]

    func knownDraftNames(for targetName: String) -> Set<String> {
        var names: Set<String> = []
        for suffix in ["draft", "drafter", "dflash"] {
            names.insert("\(targetName)-\(suffix)")
            let replaced = targetName.replacingOccurrences(of: "-mlx-", with: "-\(suffix)-mlx-")
            if replaced != targetName { names.insert(replaced) }
        }
        if let stem = mtpStem(for: targetName) {
            for quant in Self.knownQuants {
                names.insert("\(stem)-mtp-\(quant)")
            }
        }
        return names
    }

    private func mtpStem(for targetName: String) -> String? {
        for quant in Self.knownQuants where targetName.hasSuffix("-\(quant)") {
            return String(targetName.dropLast(quant.count + 1))
        }
        return nil
    }

    func draftCandidateRank(name: String, targetName: String) -> Int {
        let lower = name.lowercased()
        if lower.hasSuffix("-mtp-bf16") { return 0 }
        if let stem = mtpStem(for: targetName) {
            for quant in Self.knownQuants where targetName.hasSuffix("-\(quant)") {
                if lower == "\(stem)-mtp-\(quant)" { return 1 }
            }
            if lower.contains("-mtp-") { return 2 }
        }
        return 3
    }

    func isVisionModelType(modelType: String, architectures: [String], config: [String: Any]) -> Bool {
        if knownVLMTypes.contains(modelType) { return true }
        if config["vision_config"] != nil { return true }
        if config["image_token_id"] != nil || config["video_token_id"] != nil { return true }
        return architectures.contains {
            $0.contains("conditionalgeneration") || $0.contains("vision") || $0.contains("vlm")
        }
    }

    func templateText(at url: URL) -> String {
        let tokenizerConfig = jsonObject(at: url.appendingPathComponent("tokenizer_config.json"))
        if let template = tokenizerConfig["chat_template"] as? String { return template }
        let tokenizer = jsonObject(at: url.appendingPathComponent("tokenizer.json"))
        return tokenizer["chat_template"] as? String ?? ""
    }

    func jsonObject(at url: URL) -> [String: Any] {
        guard
            let data = try? Data(contentsOf: url),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }
}

let knownLLMTypes: Set<String> = [
    "mistral", "mixtral", "llama", "phi", "phi3", "phimoe",
    "gemma", "gemma2", "gemma3", "gemma3_text", "gemma3n",
    "gemma4", "gemma4_unified", "gemma4_text",
    "qwen2", "qwen3", "qwen3_moe", "qwen3_next",
    "qwen3_5", "qwen3_5_moe", "qwen3_5_text", "qwen3_5_mtp",
    "qwen3_8", "qwen3_8_moe", "qwen3_8_text",
    "qwen4_exp", "qwen4_moe", "qwen4_moe_text",
    "prism_hadamard_qwen35",
    "nanbeige", "minicpm", "starcoder2", "cohere", "openelm",
    "internlm2", "deepseek_v2", "deepseek_v3",
    "granite", "helium", "granitemoehybrid",
    "mimo", "mimo_v2_flash", "minimax",
    "glm4", "glm4_moe", "glm4_moe_lite",
    "acereason", "falcon_h1", "bitnet", "smollm3",
    "ernie4_5", "lfm2", "lfm3", "baichuan_m1", "exaone4",
    "gpt_oss", "lille-130m", "olmoe", "olmo2", "olmo3", "mellum",
    "bailing_moe", "lfm2_moe", "nanochat",
    "nemotron_h", "nemotron_h_puzzle", "afmoe", "jamba", "mamba2",
    "mistral3", "apertus", "hunyuan_v1_dense",
    "nemotron_labs_diffusion", "ricursive",
    "flint"
]

let knownVLMTypes: Set<String> = [
    "paligemma", "qwen2_vl", "qwen2_5_vl", "qwen3_vl", "qwen3_vl_moe",
    "qwen3_5", "qwen3_5_moe", "qwen3_8", "qwen3_8_moe",
    "qwen4_exp", "qwen4_moe",
    "idefics3", "gemma3", "gemma4", "gemma4_unified", "diffusion_gemma",
    "smolvlm", "fastvlm", "llava_qwen2",
    "pixtral", "mistral3", "lfm2_vl", "lfm2-vl", "lfm3_vl",
    "glm_ocr", "muse_glimmer", "inkling2", "inkling2_loop", "granite_docling"
]

let knownEmbedderTypes: Set<String> = [
    "bert", "roberta", "xlm-roberta", "distilbert",
    "nomic_bert", "qwen3", "lfm2",
    "gemma3", "gemma3_text", "gemma3n",
    "embedding_gemma2", "embedding_gemma2_text", "modernbert"
]

#if DEBUG || ENABLE_TESTING
    extension ModelDiscovery {
        static func _testKnownModelTypes() -> (llm: Set<String>, vlm: Set<String>, embedder: Set<String>) {
            (knownLLMTypes, knownVLMTypes, knownEmbedderTypes)
        }

        static func _testVLMRegistryContains(_ modelType: String) async -> Bool {
            await VLMTypeRegistry.shared.contains(modelType)
        }
    }
#endif
