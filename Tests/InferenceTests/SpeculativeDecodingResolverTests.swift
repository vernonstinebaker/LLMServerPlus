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
    private func makeModel(root: String, id: String, modelType: String = "qwen3") throws -> String {
        let path = URL(fileURLWithPath: root).appendingPathComponent(id).path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try "{\"model_type\":\"\(modelType)\"}".write(
            toFile: "\(path)/config.json",
            atomically: true,
            encoding: .utf8
        )
        try "{}".write(toFile: "\(path)/tokenizer.json", atomically: true, encoding: .utf8)
        try Data([1]).write(to: URL(fileURLWithPath: "\(path)/model.safetensors"))
        return path
    }
}
