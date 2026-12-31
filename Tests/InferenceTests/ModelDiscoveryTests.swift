import Foundation
import Inference
import LLMServerModels
import Testing

struct ModelDiscoveryTests {
    private func createModel(
        root: String,
        org: String = "org",
        name: String,
        config: String,
        tokenizerConfig: String? = nil,
        processorConfig: String? = nil,
        preprocessorConfig: String? = nil
    ) throws -> String {
        let modelDir = "\(root)/\(org)/\(name)"
        try FileManager.default.createDirectory(atPath: modelDir, withIntermediateDirectories: true)
        try config.write(toFile: "\(modelDir)/config.json", atomically: true, encoding: .utf8)
        try "{}".write(toFile: "\(modelDir)/tokenizer.json", atomically: true, encoding: .utf8)
        if let tokenizerConfig {
            try tokenizerConfig.write(toFile: "\(modelDir)/tokenizer_config.json", atomically: true, encoding: .utf8)
        }
        if let processorConfig {
            try processorConfig.write(toFile: "\(modelDir)/processor_config.json", atomically: true, encoding: .utf8)
        }
        if let preprocessorConfig {
            try preprocessorConfig.write(
                toFile: "\(modelDir)/preprocessor_config.json",
                atomically: true,
                encoding: .utf8
            )
        }
        try Data([1]).write(to: URL(fileURLWithPath: "\(modelDir)/model.safetensors"))
        return modelDir
    }

    private func createTempModelStructure() throws -> (String, FileManager) {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)

        // Create a valid model: org/repo with config.json, tokenizer.json, model.safetensors
        let modelDir = "\(tempDir)/mlx-community/test-model"
        try fm.createDirectory(atPath: modelDir, withIntermediateDirectories: true)
        try "{}".write(toFile: "\(modelDir)/config.json", atomically: true, encoding: .utf8)
        try "{}".write(toFile: "\(modelDir)/tokenizer.json", atomically: true, encoding: .utf8)
        try Data().write(to: URL(fileURLWithPath: "\(modelDir)/model-00001-of-00001.safetensors"))

        // Create an invalid model (missing tokenizer)
        let invalidDir = "\(tempDir)/mlx-community/bad-model"
        try fm.createDirectory(atPath: invalidDir, withIntermediateDirectories: true)
        try "{}".write(toFile: "\(invalidDir)/config.json", atomically: true, encoding: .utf8)
        try Data().write(to: URL(fileURLWithPath: "\(invalidDir)/model.safetensors"))

        // Create a file at org level (should be skipped)
        try "not a dir".write(toFile: "\(tempDir)/readme.txt", atomically: true, encoding: .utf8)

        return (tempDir, fm)
    }

    @Test("Scan finds valid models, skips invalid")
    func scanValidModels() throws {
        let (tempDir, fm) = try createTempModelStructure()
        defer { try? fm.removeItem(atPath: tempDir) }

        let discovery = ModelDiscovery(fileManager: fm)
        let models = discovery.scanModels(at: tempDir)

        #expect(models.count == 1)
        #expect(models[0].id == "mlx-community/test-model")
        #expect(models[0].name == "test-model")
        #expect(models[0].format == .safetensors)
    }

    @Test("Scan returns empty for non-existent directory")
    func scanNonExistent() {
        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: "/nonexistent/path")
        #expect(models.isEmpty)
    }

    @Test("isValidModel checks config.json")
    func missingConfig() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }

        // Only tokenizer + safetensors, no config.json
        try "{}".write(toFile: "\(tempDir)/tokenizer.json", atomically: true, encoding: .utf8)
        try Data().write(to: URL(fileURLWithPath: "\(tempDir)/model.safetensors"))

        let discovery = ModelDiscovery(fileManager: fm)
        #expect(!discovery.isValidModel(at: tempDir))
    }

    @Test("isValidModel checks tokenizer")
    func missingTokenizer() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }

        // Only config + safetensors, no tokenizer
        try "{}".write(toFile: "\(tempDir)/config.json", atomically: true, encoding: .utf8)
        try Data().write(to: URL(fileURLWithPath: "\(tempDir)/model.safetensors"))

        let discovery = ModelDiscovery(fileManager: fm)
        #expect(!discovery.isValidModel(at: tempDir))
    }

    @Test("isValidModel accepts DFlash drafters without a tokenizer")
    func dflashDrafterWithoutTokenizer() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }

        try #"{"model_type":"qwen3","dflash_config":{"mask_token_id":1,"target_layer_ids":[1]}}"#.write(
            toFile: "\(tempDir)/config.json",
            atomically: true,
            encoding: .utf8
        )
        try Data([1]).write(to: URL(fileURLWithPath: "\(tempDir)/model.safetensors"))

        let discovery = ModelDiscovery(fileManager: fm)
        #expect(discovery.isValidModel(at: tempDir))
        #expect(discovery.isDFlashDrafter(at: URL(filePath: tempDir)))
    }

    @Test("isValidModel accepts tokenizer.model (SentencePiece)")
    func sentencePieceTokenizer() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }

        try "{}".write(toFile: "\(tempDir)/config.json", atomically: true, encoding: .utf8)
        try Data().write(to: URL(fileURLWithPath: "\(tempDir)/tokenizer.model"))
        try Data().write(to: URL(fileURLWithPath: "\(tempDir)/model.safetensors"))

        let discovery = ModelDiscovery(fileManager: fm)
        #expect(discovery.isValidModel(at: tempDir))
    }

    @Test("isValidModel accepts spiece.model")
    func spieceTokenizer() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }

        try "{}".write(toFile: "\(tempDir)/config.json", atomically: true, encoding: .utf8)
        try Data().write(to: URL(fileURLWithPath: "\(tempDir)/spiece.model"))
        try Data().write(to: URL(fileURLWithPath: "\(tempDir)/model.safetensors"))

        let discovery = ModelDiscovery(fileManager: fm)
        #expect(discovery.isValidModel(at: tempDir))
    }

    @Test("Models sorted by id")
    func sortedResults() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }

        // z-model first alphabetically in dir listing, but should sort to second
        for name in ["z-model", "a-model"] {
            let dir = "\(tempDir)/org/\(name)"
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try "{}".write(toFile: "\(dir)/config.json", atomically: true, encoding: .utf8)
            try "{}".write(toFile: "\(dir)/tokenizer.json", atomically: true, encoding: .utf8)
            try Data().write(to: URL(fileURLWithPath: "\(dir)/model.safetensors"))
        }

        let discovery = ModelDiscovery(fileManager: fm)
        let models = discovery.scanModels(at: tempDir)
        #expect(models.count == 2)
        #expect(models[0].id == "org/a-model")
        #expect(models[1].id == "org/z-model")
    }

    @Test("scan detects text model capabilities and context length")
    func detectsTextCapabilities() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }
        _ = try createModel(
            root: tempDir,
            name: "qwen-text",
            config: #"{"model_type":"qwen3","max_position_embeddings":32768}"#
        )

        let model = try #require(ModelDiscovery(fileManager: fm).scanModels(at: tempDir).first)
        #expect(model.contextLength == 32768)
        #expect(model.capabilities.textGeneration == true)
        #expect(model.capabilities.visionInput == false)
        #expect(model.capabilities.embeddings == false)
        #expect(model.capabilities.speculativeDecoding == true)
        #expect(model.capabilities.kvQuantization == true)
    }

    @Test("scan detects VLM capabilities from config and processor files")
    func detectsVisionCapabilities() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }
        _ = try createModel(
            root: tempDir,
            name: "qwen-vlm",
            config: #"{"model_type":"qwen3_vl","vision_config":{},"image_token_id":151655}"#,
            processorConfig: #"{"image_processor":{"image_mean":[0.5,0.5,0.5]}}"#
        )

        let model = try #require(ModelDiscovery(fileManager: fm).scanModels(at: tempDir).first)
        #expect(model.capabilities.textGeneration == true)
        #expect(model.capabilities.visionInput == true)
        #expect(model.capabilities.embeddings == false)
    }

    @Test("scan detects embedding models")
    func detectsEmbeddingCapabilities() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }
        _ = try createModel(
            root: tempDir,
            name: "nomic-embed-text",
            config: #"{"model_type":"bert","architectures":["NomicBertModel"]}"#
        )

        let model = try #require(ModelDiscovery(fileManager: fm).scanModels(at: tempDir).first)
        #expect(model.capabilities.textGeneration == false)
        #expect(model.capabilities.embeddings == true)
        #expect(model.capabilities.speculativeDecoding == false)
        #expect(model.capabilities.kvQuantization == false)
    }

    @Test("scan detects tool calling and thinking hints from chat template")
    func detectsTemplateCapabilities() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }
        _ = try createModel(
            root: tempDir,
            name: "tool-thinking",
            config: #"{"model_type":"qwen3"}"#,
            tokenizerConfig: #"{"chat_template":"{% if tools %}<tool_call><arg_key>{{ reasoning_content }}</arg_key></tool_call>{% endif %}"}"#
        )

        let model = try #require(ModelDiscovery(fileManager: fm).scanModels(at: tempDir, detail: .full).first)
        #expect(model.capabilities.toolCalling == true)
        #expect(model.capabilities.thinking == true)
    }

    @Test("scan reports Gemma4 unified capabilities")
    func detectsGemma4UnifiedCapabilities() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }
        _ = try createModel(
            root: tempDir,
            name: "gemma4-unified",
            config: #"{"model_type":"gemma4_unified","vision_config":{}}"#,
            processorConfig: #"{"image_processor":{"image_mean":[0.5,0.5,0.5]}}"#
        )

        let model = try #require(ModelDiscovery(fileManager: fm).scanModels(at: tempDir).first)
        #expect(model.capabilities.textGeneration == true)
        #expect(model.capabilities.visionInput == true)
        #expect(model.capabilities.speculativeDecoding == false)
        #expect(model.capabilities.unsupportedReason == nil)
    }

    @Test("mtpHiddenLayerCount reads nested text_config and ignores stripped 4-bit conversions")
    func mtpHiddenLayerCountReadsNestedConfigAndWeightMap() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }

        let nested = try createModel(
            root: tempDir,
            name: "qwen38-nested",
            config: #"{"model_type":"qwen3_5","text_config":{"mtp_num_hidden_layers":1}}"#
        )
        let stripped = try createModel(
            root: tempDir,
            name: "qwen38-stripped",
            config: #"{"model_type":"qwen3_5","text_config":{"mtp_num_hidden_layers":1}}"#
        )
        try #"{"weight_map":{"language_model.norm.weight":"model.safetensors"}}"#.write(
            toFile: "\(stripped)/model.safetensors.index.json",
            atomically: true,
            encoding: .utf8
        )
        let kept = try createModel(
            root: tempDir,
            name: "qwen36-full",
            config: #"{"model_type":"qwen3_5","mtp_num_hidden_layers":1}"#
        )
        try #"{"weight_map":{"mtp.fc.weight":"model.safetensors"}}"#.write(
            toFile: "\(kept)/model.safetensors.index.json",
            atomically: true,
            encoding: .utf8
        )

        let discovery = ModelDiscovery(fileManager: fm)
        #expect(discovery.mtpHiddenLayerCount(at: URL(filePath: nested)) == 1)
        #expect(discovery.mtpHiddenLayerCount(at: URL(filePath: stripped)) == 0)
        #expect(discovery.mtpHiddenLayerCount(at: URL(filePath: kept)) == 1)
    }

    @Test("scan keeps drafter sidecars for the resolver; predicates identify them")
    func scanKeepsSidecarsForResolver() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }
        let path = try createModel(
            root: tempDir,
            org: "mlx-community",
            name: "Qwen3.8-27B-MTP-4bit",
            config: #"{"model_type":"qwen3_5_mtp","text_config":{"mtp_num_hidden_layers":1},"vision_config":{}}"#
        )

        // scanModels stays complete: the speculative-decoding resolver
        // discovers drafters from it. Client-facing filtering happens in
        // MLXService.listModels (see MLXServiceTests).
        let discovery = ModelDiscovery(fileManager: fm)
        let model = try #require(discovery.scanModels(at: tempDir).first)
        #expect(model.id == "mlx-community/Qwen3.8-27B-MTP-4bit")
        #expect(model.capabilities.speculativeDecoding == true)
        #expect(discovery.isMTPDrafter(at: URL(filePath: path)))
        #expect(discovery.isDrafterSidecar(at: URL(filePath: path)))
    }

    @Test("isMTPDrafter and capabilities recognize qwen3_8_mtp sidecars")
    func recognizesQwen38MTPSidecars() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }
        let path = try createModel(
            root: tempDir,
            org: "mlx-community",
            name: "Qwen3.8-Next-MTP-4bit",
            config: #"{"model_type":"qwen3_8_mtp","text_config":{"mtp_num_hidden_layers":1}}"#
        )

        let discovery = ModelDiscovery(fileManager: fm)
        let url = URL(filePath: path)
        #expect(discovery.isMTPDrafter(at: url))
        #expect(discovery.isDrafterSidecar(at: url))
        let caps = discovery.capabilities(at: url)
        #expect(caps.textGeneration == false)
        #expect(caps.speculativeDecoding == true)
    }

    @Test("draftModelCandidates ranks BF16 MTP above same-quant, then other MTP quants")
    func ranksCrossQuantMTPSidecars() {
        let listing = [
            ModelInfo(
                id: "mlx-community/Qwen3.8-27B-MTP-8bit",
                name: "Qwen3.8-27B-MTP-8bit",
                path: "/models/mlx-community/Qwen3.8-27B-MTP-8bit",
                sizeBytes: 1
            ),
            ModelInfo(
                id: "mlx-community/Qwen3.8-27B-4bit-dflash",
                name: "Qwen3.8-27B-4bit-dflash",
                path: "/models/mlx-community/Qwen3.8-27B-4bit-dflash",
                sizeBytes: 1
            ),
            ModelInfo(
                id: "mlx-community/Qwen3.8-27B-MTP-4bit",
                name: "Qwen3.8-27B-MTP-4bit",
                path: "/models/mlx-community/Qwen3.8-27B-MTP-4bit",
                sizeBytes: 1
            ),
            ModelInfo(
                id: "mlx-community/Qwen3.8-27B-MTP-bf16",
                name: "Qwen3.8-27B-MTP-bf16",
                path: "/models/mlx-community/Qwen3.8-27B-MTP-bf16",
                sizeBytes: 1
            )
        ]
        let candidates = ModelDiscovery().draftModelCandidates(
            for: "mlx-community/Qwen3.8-27B-4bit",
            at: "/models",
            listing: listing
        )
        #expect(candidates == [
            "mlx-community/Qwen3.8-27B-MTP-bf16",
            "mlx-community/Qwen3.8-27B-MTP-4bit",
            "mlx-community/Qwen3.8-27B-MTP-8bit",
            "mlx-community/Qwen3.8-27B-4bit-dflash"
        ])
    }
}
