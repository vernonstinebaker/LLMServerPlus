import Testing
import Foundation
import Inference
import LLMServerModels

@Suite("Integration: Model Discovery with Real Models")
struct ModelDiscoveryIntegrationTests {

    private static var modelsPath: String {
        ProcessInfo.processInfo.environment["LLM_MODELS_DIR"]
            ?? "/Volumes/EnvoyUltra/models"
    }

    private static var hasModels: Bool {
        FileManager.default.fileExists(atPath: modelsPath)
    }

    private func withModels(_ body: (String, ModelDiscovery) throws -> Void) rethrows {
        guard Self.hasModels else { return }
        try body(Self.modelsPath, ModelDiscovery())
    }

    @Test("Discovers real MLX community models")
    func discoversMLXCommunityModels() throws {
        try withModels { path, discovery in
            let models = discovery.scanModels(at: path)
            let mlxModels = models.filter { $0.id.hasPrefix("mlx-community/") }
            #expect(!mlxModels.isEmpty)
            #expect(mlxModels.contains { $0.id == "mlx-community/Qwen3.5-27B-4bit" })
        }
    }

    @Test("Discovers real LM Studio community models")
    func discoversLMStudioModels() throws {
        try withModels { path, discovery in
            let models = discovery.scanModels(at: path)
            let lmstudioModels = models.filter { $0.id.hasPrefix("lmstudio-community/") }
            #expect(!lmstudioModels.isEmpty)
            #expect(lmstudioModels.contains { $0.id == "lmstudio-community/GLM-4.7-Flash-MLX-6bit" })
        }
    }

    @Test("All discovered models have correct format")
    func allModelsHaveCorrectFormat() throws {
        try withModels { path, discovery in
            let models = discovery.scanModels(at: path)
            for model in models {
                #expect(model.format == .safetensors)
                #expect(model.sizeBytes > 0)
                #expect(!model.id.isEmpty)
                #expect(!model.name.isEmpty)
                #expect(!model.path.isEmpty)
            }
        }
    }

    @Test("Models sorted alphabetically by id")
    func modelsSortedById() throws {
        try withModels { path, discovery in
            let models = discovery.scanModels(at: path)
            let ids = models.map(\.id)
            #expect(ids == ids.sorted())
        }
    }

    @Test("Model paths exist on disk")
    func modelPathsExist() throws {
        try withModels { path, discovery in
            let models = discovery.scanModels(at: path)
            for model in models {
                #expect(FileManager.default.fileExists(atPath: model.path))
            }
        }
    }

    @Test("Each model validates as valid")
    func eachModelIsValid() throws {
        try withModels { path, discovery in
            let models = discovery.scanModels(at: path)
            for model in models {
                #expect(discovery.isValidModel(at: model.path), "\(model.id) should be valid")
            }
        }
    }

    @Test("Expected model count matches real directory")
    func expectedModelCount() throws {
        try withModels { path, discovery in
            let models = discovery.scanModels(at: path)
            #expect(models.count > 0, "Expected at least 1 model, found \(models.count)")
        }
    }

    @Test("Model size estimates are reasonable")
    func modelSizesReasonable() throws {
        try withModels { path, discovery in
            let models = discovery.scanModels(at: path)
            for model in models {
                let sizeMB = Double(model.sizeBytes) / (1024 * 1024)
                #expect(sizeMB > 1, "\(model.id) size \(sizeMB) MB seems too small")
            }
        }
    }
}
