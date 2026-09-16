import Foundation
import Inference
import LLMServerModels
import Testing

struct SpeculativeDecodingResolverTests {
    @Test("draftModelCandidates filters injected listing without scanning disk")
    func draftModelCandidatesFiltersListing() {
        let listing = [
            ModelInfo(
                id: "org/target-draft",
                name: "target-draft",
                path: "/models/org/target-draft",
                sizeBytes: 1
            ),
            ModelInfo(
                id: "org/other",
                name: "other",
                path: "/models/org/other",
                sizeBytes: 1
            )
        ]
        let discovery = ModelDiscovery()
        let candidates = discovery.draftModelCandidates(
            for: "org/target",
            at: "/models",
            listing: listing
        )
        #expect(candidates == ["org/target-draft"])
    }

    @Test("draftModelCandidates prefers BF16 MTP sidecar over same-quant MTP")
    func prefersBF16MTPSidecar() {
        let listing = [
            ModelInfo(
                id: "mlx-community/Qwen3.8-27B-MTP-4bit",
                name: "Qwen3.8-27B-MTP-4bit",
                path: "/models/mlx-community/Qwen3.8-27B-MTP-4bit",
                sizeBytes: 1
            ),
            ModelInfo(
                id: "mlx-community/Qwen3.8-27B-draft",
                name: "Qwen3.8-27B-draft",
                path: "/models/mlx-community/Qwen3.8-27B-draft",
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
        #expect(candidates.first == "mlx-community/Qwen3.8-27B-MTP-bf16")
        #expect(candidates.contains("mlx-community/Qwen3.8-27B-MTP-4bit"))
        #expect(candidates.contains("mlx-community/Qwen3.8-27B-draft") == false)
    }

    @Test("profile mtp falls back safely when the runtime lacks MTP")
    func profileMTPFallsBackSafely() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }
        let modelDir = URL(fileURLWithPath: tempDir)
            .appendingPathComponent("org")
            .appendingPathComponent("model")
        try fm.createDirectory(at: modelDir, withIntermediateDirectories: true)
        try #"{"model_type":"qwen3_5","mtp_num_hidden_layers":1}"#.write(
            to: modelDir.appendingPathComponent("config.json"),
            atomically: true,
            encoding: .utf8
        )
        try Data([0x01]).write(to: modelDir.appendingPathComponent("model.safetensors"))
        try #"{"dummy":true}"#.write(
            to: modelDir.appendingPathComponent("tokenizer.json"),
            atomically: true,
            encoding: .utf8
        )

        let resolution = SpeculativeDecodingResolver().resolve(
            request: .init(
                model: "org/model",
                messages: [.init(role: "user", content: .text("hi"))]
            ),
            modelsDirectory: tempDir,
            profile: .mtp,
            draftModelPaths: [:],
            defaultBlockSize: 8
        )
        #expect(resolution.strategy == nil)
        #expect(resolution.drafterPath == nil)
        #expect(resolution.fallbackReason == "MTP is unavailable in the current vMLX runtime")
    }

    @Test("MTP request falls back safely regardless of block size")
    func mtpRequestFallsBackSafely() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }
        let modelDir = URL(fileURLWithPath: tempDir)
            .appendingPathComponent("org")
            .appendingPathComponent("model")
        try fm.createDirectory(at: modelDir, withIntermediateDirectories: true)
        try #"{"model_type":"qwen3_5","mtp_num_hidden_layers":1}"#.write(
            to: modelDir.appendingPathComponent("config.json"),
            atomically: true,
            encoding: .utf8
        )
        try Data([0x01]).write(to: modelDir.appendingPathComponent("model.safetensors"))
        try #"{"dummy":true}"#.write(
            to: modelDir.appendingPathComponent("tokenizer.json"),
            atomically: true,
            encoding: .utf8
        )

        let resolution = SpeculativeDecodingResolver().resolve(
            request: .init(
                model: "org/model",
                messages: [.init(role: "user", content: .text("hi"))],
                draftStrategy: "mtp",
                blockSize: 64
            ),
            modelsDirectory: tempDir,
            profile: .off,
            draftModelPaths: [:],
            defaultBlockSize: 2
        )
        #expect(resolution.strategy == nil)
        #expect(resolution.drafterPath == nil)
        #expect(resolution.fallbackReason == "MTP is unavailable in the current vMLX runtime")
    }

    @Test("profile mtp ignores an on-disk MTP sidecar when unavailable")
    func profileMTPIgnoresSidecarWhenUnavailable() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }
        try writeModel(
            root: tempDir,
            id: "mlx-community/Qwen3.8-27B-4bit",
            config: #"{"model_type":"qwen3_5"}"#
        )
        try writeModel(
            root: tempDir,
            id: "mlx-community/Qwen3.8-27B-MTP-4bit",
            config: #"{"model_type":"qwen3_5_mtp","text_config":{"mtp_num_hidden_layers":1}}"#
        )
        _ = try writeModel(
            root: tempDir,
            id: "mlx-community/Qwen3.8-27B-MTP-bf16",
            config: #"{"model_type":"qwen3_5_mtp","text_config":{"mtp_num_hidden_layers":1}}"#
        )

        let resolution = SpeculativeDecodingResolver().resolve(
            request: .init(
                model: "mlx-community/Qwen3.8-27B-4bit",
                messages: [.init(role: "user", content: .text("hi"))]
            ),
            modelsDirectory: tempDir,
            profile: .mtp,
            draftModelPaths: [:]
        )
        #expect(resolution.strategy == nil)
        #expect(resolution.drafterPath == nil)
        #expect(resolution.fallbackReason == "MTP is unavailable in the current vMLX runtime")
    }

    @Test("profile mtp ignores configured MTP paths when unavailable")
    func profileMTPIgnoresConfiguredPathWhenUnavailable() throws {
        let fm = FileManager.default
        let tempDir = NSTemporaryDirectory() + "llmserverplus-test-\(UUID().uuidString)"
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tempDir) }
        try writeModel(
            root: tempDir,
            id: "mlx-community/Qwen3.8-27B-4bit",
            config: #"{"model_type":"qwen3_5"}"#
        )
        let mappedPath = try writeModel(
            root: tempDir,
            id: "mlx-community/Qwen3.8-27B-MTP-4bit",
            config: #"{"model_type":"qwen3_5_mtp","text_config":{"mtp_num_hidden_layers":1}}"#
        )
        try writeModel(
            root: tempDir,
            id: "mlx-community/Qwen3.8-27B-MTP-bf16",
            config: #"{"model_type":"qwen3_5_mtp","text_config":{"mtp_num_hidden_layers":1}}"#
        )

        let resolution = SpeculativeDecodingResolver().resolve(
            request: .init(
                model: "mlx-community/Qwen3.8-27B-4bit",
                messages: [.init(role: "user", content: .text("hi"))]
            ),
            modelsDirectory: tempDir,
            profile: .mtp,
            draftModelPaths: [
                "mlx-community/Qwen3.8-27B-4bit": mappedPath
            ]
        )
        #expect(resolution.strategy == nil)
        #expect(resolution.drafterPath == nil)
        #expect(resolution.fallbackReason == "MTP is unavailable in the current vMLX runtime")
    }

    @discardableResult
    private func writeModel(root: String, id: String, config: String) throws -> String {
        let dir = URL(fileURLWithPath: root).appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try config.write(to: dir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try Data([1]).write(to: dir.appendingPathComponent("model.safetensors"))
        try "{}".write(to: dir.appendingPathComponent("tokenizer.json"), atomically: true, encoding: .utf8)
        return dir.path
    }
}
