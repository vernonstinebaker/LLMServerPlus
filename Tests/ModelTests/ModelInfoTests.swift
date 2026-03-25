import Testing
import Foundation
import LLMServerModels

@Suite("ModelInfo Tests")
struct ModelInfoTests {
    @Test("ModelInfo initialization")
    func initModel() {
        let model = ModelInfo(
            id: "mlx-community/Qwen3-1.7B-4bit",
            name: "Qwen3-1.7B-4bit",
            path: "/tmp/models/mlx-community/Qwen3-1.7B-4bit",
            sizeBytes: 1_000_000,
            format: .safetensors
        )
        #expect(model.id == "mlx-community/Qwen3-1.7B-4bit")
        #expect(model.name == "Qwen3-1.7B-4bit")
        #expect(model.sizeBytes == 1_000_000)
        #expect(model.format == .safetensors)
    }

    @Test("ModelInfo equality")
    func equality() {
        let a = ModelInfo(id: "org/repo", name: "repo", path: "/a", sizeBytes: 100)
        let b = ModelInfo(id: "org/repo", name: "repo", path: "/a", sizeBytes: 100)
        let c = ModelInfo(id: "org/other", name: "other", path: "/b", sizeBytes: 200)
        #expect(a == b)
        #expect(a != c)
    }

    @Test("ModelInfo Codable round-trip")
    func codableRoundTrip() throws {
        let model = ModelInfo(
            id: "org/model",
            name: "model",
            path: "/path",
            sizeBytes: 42,
            format: .safetensors
        )
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let data = try encoder.encode(model)
        let decoded = try decoder.decode(ModelInfo.self, from: data)
        #expect(decoded == model)
    }
}
