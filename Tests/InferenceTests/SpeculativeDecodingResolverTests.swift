import Foundation
import Inference
import LLMServerModels
import Testing

struct SpeculativeDecodingResolverTests {
    @Test("known draft names are discovered deterministically")
    func discoversKnownDraftNames() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try makeModel(root: root, id: "org/Qwen3-8B-MLX-4bit")
        try makeModel(root: root, id: "org/Qwen3-8B-Draft-MLX-4bit")
        try makeModel(root: root, id: "org/Qwen3-8B-MLX-4bit-drafter")

        let candidates = ModelDiscovery().draftModelCandidates(for: "org/Qwen3-8B-MLX-4bit", at: root)

        #expect(candidates == ["org/Qwen3-8B-Draft-MLX-4bit", "org/Qwen3-8B-MLX-4bit-drafter"])
    }

    @Test("known MTP sidecar names are discovered for matching quants")
    func discoversMTPSidecarNames() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try makeModel(root: root, id: "mlx-community/Qwen3.8-27B-4bit")
        try makeMTPAdapter(root: root, id: "mlx-community/Qwen3.8-27B-MTP-4bit")

        let candidates = ModelDiscovery().draftModelCandidates(
            for: "mlx-community/Qwen3.8-27B-4bit",
            at: root
        )

        #expect(candidates == ["mlx-community/Qwen3.8-27B-MTP-4bit"])
    }

    @Test("configured DDTree drafter resolves to a validated model path")
    func configuredDDTreeResolution() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try makeModel(root: root, id: "org/target")
        let drafterPath = try makeModel(root: root, id: "org/drafter")
        let request = chatRequest(model: "org/target")

        let resolution = SpeculativeDecodingResolver().resolve(
            request: request,
            modelsDirectory: root,
            profile: .ddtree,
            draftModelPaths: ["org/target": drafterPath]
        )

        #expect(resolution.strategy == .ddtree(branchingBudget: 16, blockSize: 4))
        #expect(resolution.drafterPath == drafterPath)
        #expect(resolution.fallbackReason == nil)
    }

    @Test("request draft settings override configured profile and mapping")
    func requestOverridesConfiguration() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try makeModel(root: root, id: "org/target")
        let configured = try makeModel(root: root, id: "org/configured")
        let requested = try makeModel(root: root, id: "org/requested")
        let request = chatRequest(
            model: "org/target",
            draftModel: "org/requested",
            draftStrategy: "dflash",
            blockSize: 8
        )

        let resolution = SpeculativeDecodingResolver().resolve(
            request: request,
            modelsDirectory: root,
            profile: .ddtree,
            draftModelPaths: ["org/target": configured]
        )

        #expect(resolution.strategy == .dflash(blockSize: 8))
        #expect(resolution.drafterPath == requested)
        #expect(resolution.fallbackReason == nil)
    }

    @Test("unsafe, missing, and incompatible drafters fall back to autoregressive decoding")
    func invalidDraftersFallBack() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try makeModel(root: root, id: "org/target")
        try makeModel(root: root, id: "org/incompatible", modelType: "llama")
        let resolver = SpeculativeDecodingResolver()

        let outside = resolver.resolve(
            request: chatRequest(model: "org/target", draftStrategy: "dflash", drafterPath: "/tmp/drafter"),
            modelsDirectory: root,
            profile: .off,
            draftModelPaths: [:]
        )
        let missing = resolver.resolve(
            request: chatRequest(model: "org/target"),
            modelsDirectory: root,
            profile: .dflash,
            draftModelPaths: ["org/target": "org/missing"]
        )
        let incompatible = resolver.resolve(
            request: chatRequest(model: "org/target"),
            modelsDirectory: root,
            profile: .dflash,
            draftModelPaths: ["org/target": "org/incompatible"]
        )

        #expect(outside.strategy == nil)
        #expect(outside.fallbackReason == "drafter path is outside the models directory")
        #expect(missing.strategy == nil)
        #expect(missing.fallbackReason == "drafter model is missing or invalid")
        #expect(incompatible.strategy == nil)
        #expect(incompatible.fallbackReason == "drafter model type does not match the target model")
    }

    @Test("DFlash drafters resolve against a qwen3_5 target without a matching model_type")
    func dflashDrafterSkipsModelTypeMatch() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try makeModel(root: root, id: "mlx-community/Qwen3.6-27B-4bit", modelType: "qwen3_5")
        let drafterPath = try makeDFlashDrafter(root: root, id: "z-lab/Qwen3.6-27B-DFlash")

        let resolution = SpeculativeDecodingResolver().resolve(
            request: chatRequest(
                model: "mlx-community/Qwen3.6-27B-4bit",
                draftModel: "z-lab/Qwen3.6-27B-DFlash",
                draftStrategy: "dflash"
            ),
            modelsDirectory: root,
            profile: .off,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == .dflash(blockSize: 4))
        #expect(resolution.drafterPath == drafterPath)
        #expect(resolution.isActive)
    }

    @Test("request draft_strategy=mtp uses the target checkpoint as the drafter")
    func requestMTPUsesTargetCheckpoint() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let targetPath = try makeModel(
            root: root,
            id: "org/target",
            modelType: "qwen3_5",
            extraConfig: ["mtp_num_hidden_layers": 1]
        )
        let request = chatRequest(model: "org/target", draftStrategy: "mtp", blockSize: 8)

        let resolution = SpeculativeDecodingResolver().resolve(
            request: request,
            modelsDirectory: root,
            profile: .off,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == .mtp(blockSize: 8))
        #expect(resolution.drafterPath == targetPath)
        #expect(resolution.fallbackReason == nil)
        #expect(resolution.isActive)
    }

    @Test("auto profile prefers in-checkpoint MTP over a DFlash drafter")
    func autoProfilePrefersMTP() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let targetPath = try makeModel(
            root: root,
            id: "org/target",
            modelType: "qwen3_5",
            extraConfig: ["mtp_num_hidden_layers": 1]
        )
        try makeModel(root: root, id: "org/target-Draft")

        let resolution = SpeculativeDecodingResolver().resolve(
            request: chatRequest(model: "org/target"),
            modelsDirectory: root,
            profile: .auto,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == .mtp(blockSize: 4))
        #expect(resolution.drafterPath == targetPath)
    }

    @Test("MTP works for vision models that declare mtp_num_hidden_layers")
    func mtpAllowsVisionTargets() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let targetPath = try makeVisionMTPModel(root: root, id: "org/qwen38")
        let request = chatRequest(model: "org/qwen38", draftStrategy: "mtp")

        let resolution = SpeculativeDecodingResolver().resolve(
            request: request,
            modelsDirectory: root,
            profile: .off,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == .mtp(blockSize: 4))
        #expect(resolution.drafterPath == targetPath)
        #expect(resolution.isActive)
    }

    @Test("mtp profile falls back when the target has no MTP layers")
    func mtpProfileWithoutLayersFallsBack() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try makeModel(root: root, id: "org/target")

        let resolution = SpeculativeDecodingResolver().resolve(
            request: chatRequest(model: "org/target"),
            modelsDirectory: root,
            profile: .mtp,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == nil)
        #expect(resolution.fallbackReason == "target model does not declare MTP layers")
    }

    @Test("request draft_strategy=mtp reads nested text_config MTP layers")
    func requestMTPReadsNestedTextConfig() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let targetPath = try makeModel(root: root, id: "org/qwen38", modelType: "qwen3_5")
        try #"{"model_type":"qwen3_5","text_config":{"mtp_num_hidden_layers":1}}"#.write(
            toFile: "\(targetPath)/config.json",
            atomically: true,
            encoding: .utf8
        )
        let request = chatRequest(model: "org/qwen38", draftStrategy: "mtp")

        let resolution = SpeculativeDecodingResolver().resolve(
            request: request,
            modelsDirectory: root,
            profile: .off,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == .mtp(blockSize: 4))
        #expect(resolution.drafterPath == targetPath)
        #expect(resolution.isActive)
    }

    @Test("MTP is not selected when a sharded conversion dropped mtp tensors")
    func strippedMTPWeightsDoNotResolve() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let path = try makeModel(
            root: root,
            id: "org/qwen38",
            modelType: "qwen3_5"
        )
        let nested = """
        {"model_type":"qwen3_5","text_config":{"mtp_num_hidden_layers":1}}
        """
        try nested.write(toFile: "\(path)/config.json", atomically: true, encoding: .utf8)
        try #"{"weight_map":{"language_model.norm.weight":"model.safetensors"}}"#.write(
            toFile: "\(path)/model.safetensors.index.json",
            atomically: true,
            encoding: .utf8
        )

        let resolution = SpeculativeDecodingResolver().resolve(
            request: chatRequest(model: "org/qwen38", draftStrategy: "mtp"),
            modelsDirectory: root,
            profile: .off,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == nil)
        #expect(resolution.fallbackReason == "target model does not declare MTP layers")
    }

    @Test("stripped 4-bit conversions resolve a sibling MTP sidecar")
    func strippedMTPUsesSiblingAdapter() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let path = try makeModel(
            root: root,
            id: "mlx-community/Qwen3.8-27B-4bit",
            modelType: "qwen3_5"
        )
        try #"{"model_type":"qwen3_5","text_config":{"mtp_num_hidden_layers":1}}"#.write(
            toFile: "\(path)/config.json",
            atomically: true,
            encoding: .utf8
        )
        try #"{"weight_map":{"language_model.norm.weight":"model.safetensors"}}"#.write(
            toFile: "\(path)/model.safetensors.index.json",
            atomically: true,
            encoding: .utf8
        )
        let adapterPath = try makeMTPAdapter(root: root, id: "mlx-community/Qwen3.8-27B-MTP-4bit")

        let resolution = SpeculativeDecodingResolver().resolve(
            request: chatRequest(model: "mlx-community/Qwen3.8-27B-4bit", draftStrategy: "mtp"),
            modelsDirectory: root,
            profile: .off,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == .mtp(blockSize: 4))
        #expect(resolution.drafterPath == adapterPath)
        #expect(resolution.isActive)
    }

    @Test("auto profile uses a sibling MTP sidecar when in-checkpoint heads are stripped")
    func autoProfileUsesSiblingMTPAdapter() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let path = try makeModel(
            root: root,
            id: "mlx-community/Qwen3.8-27B-4bit",
            modelType: "qwen3_5"
        )
        try #"{"weight_map":{"language_model.norm.weight":"model.safetensors"}}"#.write(
            toFile: "\(path)/model.safetensors.index.json",
            atomically: true,
            encoding: .utf8
        )
        let adapterPath = try makeMTPAdapter(root: root, id: "mlx-community/Qwen3.8-27B-MTP-4bit")

        let resolution = SpeculativeDecodingResolver().resolve(
            request: chatRequest(model: "mlx-community/Qwen3.8-27B-4bit"),
            modelsDirectory: root,
            profile: .auto,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == .mtp(blockSize: 4))
        #expect(resolution.drafterPath == adapterPath)
        #expect(resolution.isActive)
    }

    @Test("in-checkpoint MTP is preferred over a sibling adapter")
    func inCheckpointMTPPreferredOverSibling() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let targetPath = try makeModel(
            root: root,
            id: "org/Qwen3.8-27B-4bit",
            modelType: "qwen3_5",
            extraConfig: ["mtp_num_hidden_layers": 1]
        )
        try makeMTPAdapter(root: root, id: "org/Qwen3.8-27B-MTP-4bit")

        let resolution = SpeculativeDecodingResolver().resolve(
            request: chatRequest(model: "org/Qwen3.8-27B-4bit", draftStrategy: "mtp"),
            modelsDirectory: root,
            profile: .off,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == .mtp(blockSize: 4))
        #expect(resolution.drafterPath == targetPath)
        #expect(resolution.isActive)
    }

    @Test("request draft_model selects a split MTP adapter")
    func requestDraftModelSelectsMTPAdapter() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try makeModel(root: root, id: "org/target", modelType: "qwen3_5")
        let adapterPath = try makeMTPAdapter(root: root, id: "org/Qwen3.8-27B-MTP-4bit")

        let resolution = SpeculativeDecodingResolver().resolve(
            request: chatRequest(
                model: "org/target",
                draftModel: "org/Qwen3.8-27B-MTP-4bit",
                draftStrategy: "mtp"
            ),
            modelsDirectory: root,
            profile: .off,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == .mtp(blockSize: 4))
        #expect(resolution.drafterPath == adapterPath)
        #expect(resolution.isActive)
    }

    @Test("request MTP adapter must be a qwen3_5_mtp checkpoint")
    func requestInvalidMTPAdapterFallsBack() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try makeModel(root: root, id: "org/target", modelType: "qwen3_5")
        try makeModel(root: root, id: "org/not-mtp")

        let resolution = SpeculativeDecodingResolver().resolve(
            request: chatRequest(
                model: "org/target",
                draftModel: "org/not-mtp",
                draftStrategy: "mtp"
            ),
            modelsDirectory: root,
            profile: .off,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == nil)
        #expect(resolution.fallbackReason == "request MTP adapter is missing or invalid")
    }

    @Test("vision targets can use a split MTP sidecar")
    func visionTargetUsesSiblingMTPAdapter() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        _ = try makeVisionMTPModel(root: root, id: "mlx-community/Qwen3.8-27B-4bit", includeMTPLayers: false)
        let adapterPath = try makeMTPAdapter(root: root, id: "mlx-community/Qwen3.8-27B-MTP-4bit")

        let resolution = SpeculativeDecodingResolver().resolve(
            request: chatRequest(model: "mlx-community/Qwen3.8-27B-4bit", draftStrategy: "mtp"),
            modelsDirectory: root,
            profile: .off,
            draftModelPaths: [:]
        )

        #expect(resolution.strategy == .mtp(blockSize: 4))
        #expect(resolution.drafterPath == adapterPath)
        #expect(resolution.isActive)
    }

    private func chatRequest(
        model: String,
        draftModel: String? = nil,
        draftStrategy: String? = nil,
        drafterPath: String? = nil,
        blockSize: Int? = nil
    ) -> OpenAIModels.ChatCompletionRequest {
        .init(
            model: model,
            messages: [.init(role: "user", content: .text("hello"))],
            draftModel: draftModel,
            draftStrategy: draftStrategy,
            drafterPath: drafterPath,
            blockSize: blockSize
        )
    }

    private func makeRoot() throws -> String {
        let root = NSTemporaryDirectory() + "llmserverplus-speculative-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        return root
    }

    @discardableResult
    private func makeModel(
        root: String,
        id: String,
        modelType: String = "qwen3",
        extraConfig: [String: Int] = [:]
    ) throws -> String {
        let path = URL(fileURLWithPath: root).appendingPathComponent(id).path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        var config: [String: Any] = ["model_type": modelType]
        for (key, value) in extraConfig {
            config[key] = value
        }
        let data = try JSONSerialization.data(withJSONObject: config)
        try data.write(to: URL(fileURLWithPath: "\(path)/config.json"))
        try "{}".write(toFile: "\(path)/tokenizer.json", atomically: true, encoding: .utf8)
        try Data([1]).write(to: URL(fileURLWithPath: "\(path)/model.safetensors"))
        return path
    }

    @discardableResult
    private func makeDFlashDrafter(root: String, id: String) throws -> String {
        let path = URL(fileURLWithPath: root).appendingPathComponent(id).path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let config: [String: Any] = [
            "model_type": "qwen3",
            "architectures": ["DFlashDraftModel"],
            "dflash_config": [
                "mask_token_id": 248_070,
                "target_layer_ids": [1, 16, 31]
            ]
        ]
        try JSONSerialization.data(withJSONObject: config)
            .write(to: URL(fileURLWithPath: "\(path)/config.json"))
        try Data([1]).write(to: URL(fileURLWithPath: "\(path)/model.safetensors"))
        return path
    }

    @discardableResult
    private func makeMTPAdapter(root: String, id: String) throws -> String {
        let path = URL(fileURLWithPath: root).appendingPathComponent(id).path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let config: [String: Any] = [
            "model_type": "qwen3_5_mtp",
            "text_config": ["mtp_num_hidden_layers": 1],
            "vision_config": [:] as [String: Any]
        ]
        try JSONSerialization.data(withJSONObject: config)
            .write(to: URL(fileURLWithPath: "\(path)/config.json"))
        try "{}".write(toFile: "\(path)/tokenizer.json", atomically: true, encoding: .utf8)
        try Data([1]).write(to: URL(fileURLWithPath: "\(path)/model.safetensors"))
        return path
    }

    @discardableResult
    private func makeVisionMTPModel(root: String, id: String, includeMTPLayers: Bool = true) throws -> String {
        let path = URL(fileURLWithPath: root).appendingPathComponent(id).path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        var config: [String: Any] = [
            "model_type": "qwen3_5",
            "vision_config": ["hidden_size": 1024],
            "image_token_id": 151_655
        ]
        if includeMTPLayers {
            config["mtp_num_hidden_layers"] = 1
        }
        let data = try JSONSerialization.data(withJSONObject: config)
        try data.write(to: URL(fileURLWithPath: "\(path)/config.json"))
        let preprocessor: [String: Any] = ["image_mean": [0.5, 0.5, 0.5]]
        try JSONSerialization.data(withJSONObject: preprocessor)
            .write(to: URL(fileURLWithPath: "\(path)/preprocessor_config.json"))
        try "{}".write(toFile: "\(path)/tokenizer.json", atomically: true, encoding: .utf8)
        try Data([1]).write(to: URL(fileURLWithPath: "\(path)/model.safetensors"))
        return path
    }
}
