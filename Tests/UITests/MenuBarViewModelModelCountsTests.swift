import Foundation
import LLMServerModels
import LLMServerUI
import Testing

struct MenuBarViewModelModelCountsTests {
    @Test("loadModelCounts uses filesystem when server health is unavailable")
    func loadModelCountsUsesFilesystemFallback() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("llmserverplus-model-counts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let orgDir = root.appendingPathComponent("org", isDirectory: true)
        let modelDir = orgDir.appendingPathComponent("model-a", isDirectory: true)
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: modelDir.appendingPathComponent("config.json"))
        try Data("{}".utf8).write(to: modelDir.appendingPathComponent("tokenizer.json"))
        try Data([0]).write(to: modelDir.appendingPathComponent("weights.safetensors"))

        let config = ServerConfig(
            port: 59_999,
            modelsDirectory: root.path,
            providers: []
        )

        let counts = await MenuBarViewModel.loadModelCounts(config: config)

        #expect(counts.local == 1)
        #expect(counts.remote == 0)
    }
}
