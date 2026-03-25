import Testing
import Foundation
import Inference
import LLMServerModels
import Foundation

@Suite("ModelDiscovery Tests")
struct ModelDiscoveryTests {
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
}
