import Testing
import Foundation
import Inference
import LLMServerModels

@Suite("Integration: Model Discovery with Real Models")
struct ModelDiscoveryIntegrationTests {

    private let realModelsPath = "/Volumes/EnvoyUltra/models"

    private func hasRealModels() -> Bool {
        FileManager.default.fileExists(atPath: realModelsPath)
    }

    @Test("Discovers real MLX community models")
    func discoversMLXCommunityModels() throws {
        guard hasRealModels() else {
            throw XCTSkip("Real models not available at \(realModelsPath)")
        }

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: realModelsPath)

        let mlxModels = models.filter { $0.id.hasPrefix("mlx-community/") }
        #expect(!mlxModels.isEmpty)
        #expect(mlxModels.contains { $0.id == "mlx-community/Qwen3.5-27B-4bit" })
    }

    @Test("Discovers real LM Studio community models")
    func discoversLMStudioModels() throws {
        guard hasRealModels() else {
            throw XCTSkip("Real models not available at \(realModelsPath)")
        }

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: realModelsPath)

        let lmstudioModels = models.filter { $0.id.hasPrefix("lmstudio-community/") }
        #expect(!lmstudioModels.isEmpty)
        #expect(lmstudioModels.contains { $0.id == "lmstudio-community/GLM-4.7-Flash-MLX-6bit" })
    }

    @Test("All discovered models have correct format")
    func allModelsHaveCorrectFormat() throws {
        guard hasRealModels() else {
            throw XCTSkip("Real models not available at \(realModelsPath)")
        }

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: realModelsPath)

        for model in models {
            #expect(model.format == .safetensors)
            #expect(model.sizeBytes > 0)
            #expect(!model.id.isEmpty)
            #expect(!model.name.isEmpty)
            #expect(!model.path.isEmpty)
        }
    }

    @Test("Models sorted alphabetically by id")
    func modelsSortedById() throws {
        guard hasRealModels() else {
            throw XCTSkip("Real models not available at \(realModelsPath)")
        }

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: realModelsPath)

        let ids = models.map(\.id)
        #expect(ids == ids.sorted())
    }

    @Test("Model paths exist on disk")
    func modelPathsExist() throws {
        guard hasRealModels() else {
            throw XCTSkip("Real models not available at \(realModelsPath)")
        }

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: realModelsPath)

        for model in models {
            #expect(FileManager.default.fileExists(atPath: model.path))
        }
    }

    @Test("Each model validates as valid")
    func eachModelIsValid() throws {
        guard hasRealModels() else {
            throw XCTSkip("Real models not available at \(realModelsPath)")
        }

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: realModelsPath)

        for model in models {
            #expect(discovery.isValidModel(at: model.path),
                    "\(model.id) should be valid")
        }
    }

    @Test("Expected model count matches real directory")
    func expectedModelCount() throws {
        guard hasRealModels() else {
            throw XCTSkip("Real models not available at \(realModelsPath)")
        }

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: realModelsPath)

        // We know there are 6 models: 3 mlx-community + 3 lmstudio-community
        #expect(models.count == 6, "Expected 6 models, found \(models.count)")
    }

    @Test("Model size estimates are reasonable")
    func modelSizesReasonable() throws {
        guard hasRealModels() else {
            throw XCTSkip("Real models not available at \(realModelsPath)")
        }

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: realModelsPath)

        for model in models {
            let sizeMB = Double(model.sizeBytes) / (1024 * 1024)
            // All models should be at least 1MB (they're LLMs)
            #expect(sizeMB > 1, "\(model.id) size \(sizeMB) MB seems too small")
        }
    }
}

// Minimal XCTSkip equivalent for Swift Testing
struct XCTSkip: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { self.description = message }
}
