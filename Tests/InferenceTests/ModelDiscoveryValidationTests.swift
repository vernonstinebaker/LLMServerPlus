import Foundation
@testable import Inference
import LLMServerModels
import MLXEmbedders
import MLXLLM
import Testing

struct ModelDiscoveryValidationTests {
    private func createModelDir(
        root: String,
        org: String = "org",
        name: String,
        config: String = #"{"model_type":"llama"}"#,
        tokenizer: Bool = true,
        weights: [String] = ["model.safetensors"],
        weightsData: [Data] = [Data([1, 2, 3])],
        extraFiles: [String: String] = [:]
    ) throws -> String {
        let modelDir = "\(root)/\(org)/\(name)"
        try FileManager.default.createDirectory(atPath: modelDir, withIntermediateDirectories: true)
        try config.write(toFile: "\(modelDir)/config.json", atomically: true, encoding: .utf8)
        if tokenizer {
            try "{}".write(toFile: "\(modelDir)/tokenizer.json", atomically: true, encoding: .utf8)
        }
        for (index, name) in weights.enumerated() {
            let data = index < weightsData.count ? weightsData[index] : Data([1])
            try data.write(to: URL(fileURLWithPath: "\(modelDir)/\(name)"))
        }
        for (fileName, content) in extraFiles {
            try content.write(toFile: "\(modelDir)/\(fileName)", atomically: true, encoding: .utf8)
        }
        return modelDir
    }

    // MARK: - Shard validation

    @Test("sharded model with all shards passes validation")
    func allShardsPresent() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        let index = """
        {"weight_map":{"model.layers.0":"model-00001-of-00003.safetensors",
        "model.layers.1":"model-00002-of-00003.safetensors",
        "model.layers.2":"model-00003-of-00003.safetensors"}}
        """

        let modelDir = try createModelDir(
            root: tempDir,
            name: "sharded-model",
            weights: [
                "model-00001-of-00003.safetensors",
                "model-00002-of-00003.safetensors",
                "model-00003-of-00003.safetensors"
            ]
        )
        try index.write(toFile: "\(modelDir)/model.safetensors.index.json", atomically: true, encoding: .utf8)

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        #expect(models[0].capabilities.unsupportedReason == nil)
    }

    @Test("sharded model with missing shard fails validation with shard name")
    func missingShardFails() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        let index = """
        {"weight_map":{"model.layers.0":"model-00001-of-00003.safetensors",
        "model.layers.1":"model-00002-of-00003.safetensors",
        "model.layers.2":"model-00003-of-00003.safetensors"}}
        """

        let modelDir = try createModelDir(
            root: tempDir,
            name: "incomplete-sharded",
            weights: ["model-00001-of-00003.safetensors", "model-00003-of-00003.safetensors"]
        )
        try index.write(toFile: "\(modelDir)/model.safetensors.index.json", atomically: true, encoding: .utf8)

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        let reason = try #require(models[0].capabilities.unsupportedReason)
        #expect(reason.contains("model-00002-of-00003.safetensors"))
    }

    @Test("single safetensors without index file passes validation")
    func singleFileNoIndex() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(root: tempDir, name: "single-file")

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        #expect(models[0].capabilities.unsupportedReason == nil)
    }

    // MARK: - Corrupt config / zero-byte weights

    @Test("corrupt config.json surfaces unsupportedReason")
    func corruptConfigFails() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        let modelDir = "\(tempDir)/org/corrupt-config"
        try FileManager.default.createDirectory(atPath: modelDir, withIntermediateDirectories: true)
        try "not valid json {{{".write(toFile: "\(modelDir)/config.json", atomically: true, encoding: .utf8)
        try "{}".write(toFile: "\(modelDir)/tokenizer.json", atomically: true, encoding: .utf8)
        try Data([1]).write(to: URL(fileURLWithPath: "\(modelDir)/model.safetensors"))

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        let reason = try #require(models[0].capabilities.unsupportedReason)
        #expect(reason.contains("config"))
    }

    @Test("zero-byte safetensors surfaces unsupportedReason")
    func zeroByteWeightsFail() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(
            root: tempDir,
            name: "zero-weights",
            weights: ["model.safetensors"],
            weightsData: [Data()]
        )

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        let reason = try #require(models[0].capabilities.unsupportedReason)
        #expect(reason.contains("weight") || reason.contains("safetensors"))
    }

    // MARK: - Symlink-aware size

    @Test("directorySize ignores nested non-weight files")
    func directorySizeIgnoresNestedFiles() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        let modelDir = "\(tempDir)/org/fast-model"
        try FileManager.default.createDirectory(atPath: modelDir, withIntermediateDirectories: true)
        try #"{"model_type":"llama"}"#.write(toFile: "\(modelDir)/config.json", atomically: true, encoding: .utf8)
        try "{}".write(toFile: "\(modelDir)/tokenizer.json", atomically: true, encoding: .utf8)
        try Data(repeating: 0xAB, count: 1024).write(to: URL(fileURLWithPath: "\(modelDir)/model.safetensors"))

        let nestedDir = "\(modelDir)/cache"
        try FileManager.default.createDirectory(atPath: nestedDir, withIntermediateDirectories: true)
        try Data(repeating: 0xCD, count: 8_192_000).write(to: URL(fileURLWithPath: "\(nestedDir)/huge.bin"))

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        #expect(models[0].sizeBytes == 1024)
    }

    @Test("computeWeightsSizeBytes sums top-level safetensors only")
    func computeWeightsSizeBytesTopLevelOnly() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        let modelDir = "\(tempDir)/org/fast-model"
        try FileManager.default.createDirectory(atPath: modelDir, withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 2048).write(to: URL(fileURLWithPath: "\(modelDir)/model.safetensors"))

        let nestedDir = "\(modelDir)/cache"
        try FileManager.default.createDirectory(atPath: nestedDir, withIntermediateDirectories: true)
        try Data(repeating: 0xCD, count: 8_192_000).write(to: URL(fileURLWithPath: "\(nestedDir)/nested.safetensors"))

        #expect(computeWeightsSizeBytes(at: URL(fileURLWithPath: modelDir)) == 2048)
    }

    @Test("listing detail skips tokenizer hints")
    func listingSkipsTokenizerHints() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(
            root: tempDir,
            name: "template-only-tools",
            config: #"{"model_type":"llama"}"#,
            extraFiles: [
                "tokenizer_config.json": #"{"chat_template":"{% if tools %}<tool_call><arg_key></arg_key></tool_call>{% endif %}"}"#
            ]
        )

        let discovery = ModelDiscovery()
        let listing = try #require(discovery.scanModels(at: tempDir, detail: .listing).first)
        let full = try #require(discovery.scanModels(at: tempDir, detail: .full).first)
        #expect(listing.capabilities.toolCalling == false)
        #expect(full.capabilities.toolCalling == true)
    }

    @Test("countModels matches listing scan count")
    func countModelsMatchesListing() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(root: tempDir, name: "one")
        _ = try createModelDir(root: tempDir, name: "two")

        let discovery = ModelDiscovery()
        #expect(discovery.countModels(at: tempDir) == 2)
        #expect(discovery.scanModels(at: tempDir, detail: .listing).count == 2)
    }

    @Test("listing vision uses model type without preprocessor files")
    func listingVisionUsesModelTypeOnly() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(
            root: tempDir,
            name: "typed-vlm",
            config: #"{"model_type":"qwen2_vl","vision_config":{}}"#
        )

        let discovery = ModelDiscovery()
        let listing = try #require(discovery.scanModels(at: tempDir, detail: .listing).first)
        let full = try #require(discovery.scanModels(at: tempDir, detail: .full).first)
        #expect(listing.capabilities.visionInput == true)
        #expect(full.capabilities.visionInput == false)
    }

    @Test("directorySize resolves symlinks to target file size")
    func symlinkAwareSize() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        let realFile = "\(tempDir)/real-weights.bin"
        let payload = Data(repeating: 0xFF, count: 4096)
        try payload.write(to: URL(fileURLWithPath: realFile))

        let modelDir = "\(tempDir)/org/symlinked-model"
        try FileManager.default.createDirectory(atPath: modelDir, withIntermediateDirectories: true)
        try #"{"model_type":"llama"}"#.write(toFile: "\(modelDir)/config.json", atomically: true, encoding: .utf8)
        try "{}".write(toFile: "\(modelDir)/tokenizer.json", atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            atPath: "\(modelDir)/model.safetensors",
            withDestinationPath: realFile
        )

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        #expect(models[0].sizeBytes >= 4096)
    }

    // MARK: - Extended metadata

    @Test("ModelInfo includes quantization bits from config")
    func quantizationBits() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(
            root: tempDir,
            name: "quantized-model",
            config: #"{"model_type":"llama","quantization":{"bits":4}}"#
        )

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        #expect(models[0].quantizationBits == 4)
    }

    @Test("ModelInfo includes modification date from model directory")
    func modificationDate() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(root: tempDir, name: "dated-model")

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        #expect(models[0].modificationDate != nil)
    }

    @Test("ModelInfo quantizationBits is nil when not present")
    func quantizationNil() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(root: tempDir, name: "no-quant")

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        #expect(models[0].quantizationBits == nil)
    }

    // MARK: - Memory fit

    @Test("MemoryFit fits when model is small relative to available memory")
    func memoryFitFits() {
        let estimate = MemoryFitEstimate.estimate(
            modelWeightsBytes: 5_000_000_000,
            quantizationBits: 4,
            availableMemoryBytes: 32_000_000_000,
            wiredLimitBytes: nil
        )
        #expect(estimate.status == .fits)
    }

    @Test("MemoryFit doesNotFit when model exceeds available memory")
    func memoryFitDoesNotFit() {
        let estimate = MemoryFitEstimate.estimate(
            modelWeightsBytes: 40_000_000_000,
            quantizationBits: 4,
            availableMemoryBytes: 16_000_000_000,
            wiredLimitBytes: nil
        )
        #expect(estimate.status == .doesNotFit)
    }

    @Test("MemoryFit tight when model is close to available memory")
    func memoryFitTight() {
        let estimate = MemoryFitEstimate.estimate(
            modelWeightsBytes: 12_000_000_000,
            quantizationBits: 4,
            availableMemoryBytes: 16_000_000_000,
            wiredLimitBytes: nil
        )
        #expect(estimate.status == .tight)
    }

    @Test("MemoryFit uses wired limit when set")
    func memoryFitUsesWiredLimit() {
        let estimate = MemoryFitEstimate.estimate(
            modelWeightsBytes: 5_000_000_000,
            quantizationBits: 4,
            availableMemoryBytes: 64_000_000_000,
            wiredLimitBytes: 4_000_000_000
        )
        #expect(estimate.status == .doesNotFit)
        #expect(estimate.availableMemoryBytes == 4_000_000_000)
    }

    @Test("MemoryFit includes overhead factor for quantized models")
    func memoryFitOverhead() {
        let weights: Int64 = 10_000_000_000
        let available: Int64 = 20_000_000_000
        let estimate4bit = MemoryFitEstimate.estimate(
            modelWeightsBytes: weights,
            quantizationBits: 4,
            availableMemoryBytes: available,
            wiredLimitBytes: nil
        )
        let estimate8bit = MemoryFitEstimate.estimate(
            modelWeightsBytes: weights,
            quantizationBits: 8,
            availableMemoryBytes: available,
            wiredLimitBytes: nil
        )
        #expect(estimate4bit.estimatedUsageBytes != estimate8bit.estimatedUsageBytes)
    }

    // MARK: - Discoverable vs loadable

    @Test("unsupported model_type surfaces unsupportedReason")
    func unsupportedModelType() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(
            root: tempDir,
            name: "unknown-type",
            config: #"{"model_type":"totally_fake_architecture"}"#
        )

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        let reason = try #require(models[0].capabilities.unsupportedReason)
        #expect(reason.contains("totally_fake_architecture"))
    }

    @Test("known LLM model_type passes without unsupportedReason")
    func knownLLMType() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(
            root: tempDir,
            name: "llama-model",
            config: #"{"model_type":"llama"}"#
        )

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        #expect(models[0].capabilities.unsupportedReason == nil)
    }

    @Test("flint model_type passes discovery validation")
    func flintModelType() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(
            root: tempDir,
            org: "RecursiveSI",
            name: "flint-int4",
            config: #"{"model_type":"flint"}"#,
            weights: [
                "model-00000.safetensors",
                "model-00001.safetensors",
                "model-00002.safetensors",
                "model-00003.safetensors",
                "model-00004.safetensors"
            ]
        )

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        #expect(models[0].capabilities.unsupportedReason == nil)
    }

    @Test("known VLM model_type passes without unsupportedReason")
    func knownVLMType() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(
            root: tempDir,
            name: "qwen-vlm",
            config: #"{"model_type":"qwen2_vl","vision_config":{}}"#,
            extraFiles: ["processor_config.json": #"{"image_processor":{"image_mean":[0.5]}}"#]
        )

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        #expect(models[0].capabilities.unsupportedReason == nil)
    }

    @Test("missing model_type field passes (vMLX infers at load)")
    func missingModelType() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        _ = try createModelDir(
            root: tempDir,
            name: "no-type",
            config: "{}"
        )

        let discovery = ModelDiscovery()
        let models = discovery.scanModels(at: tempDir, detail: .full)
        #expect(models.count == 1)
        #expect(models[0].capabilities.unsupportedReason == nil)
    }

    @Test("all 20 drifted model types pass discovery validation with expected vision flags")
    func newlySyncedModelTypesPassValidation() throws {
        let tempDir = try createTempDir()
        defer { try? FileManager.default.removeItem(atPath: tempDir) }

        let allNewTypes = [
            "qwen3_8", "qwen3_8_moe", "qwen3_8_text",
            "qwen4_exp", "qwen4_moe", "qwen4_moe_text",
            "prism_hadamard_qwen35", "helium", "lfm3", "mellum",
            "nemotron_h_puzzle", "ricursive",
            "diffusion_gemma", "lfm3_vl", "inkling2", "inkling2_loop", "granite_docling",
            "embedding_gemma2", "embedding_gemma2_text", "modernbert"
        ]
        for modelType in allNewTypes {
            _ = try createModelDir(
                root: tempDir,
                name: modelType,
                config: #"{"model_type":"\#(modelType)"}"#
            )
        }

        let discovery = ModelDiscovery()
        let fullModels = Dictionary(
            uniqueKeysWithValues: discovery.scanModels(at: tempDir, detail: .full).map { ($0.name, $0) }
        )
        let listingModels = Dictionary(
            uniqueKeysWithValues: discovery.scanModels(at: tempDir, detail: .listing).map { ($0.name, $0) }
        )
        #expect(fullModels.count == allNewTypes.count)
        for modelType in allNewTypes {
            #expect(
                fullModels[modelType]?.capabilities.unsupportedReason == nil,
                "Expected \(modelType) to pass validation"
            )
        }
        #expect(listingModels["prism_hadamard_qwen35"]?.capabilities.visionInput == false)
        for vlmType in ["diffusion_gemma", "lfm3_vl", "inkling2", "inkling2_loop", "granite_docling"] {
            #expect(
                listingModels[vlmType]?.capabilities.visionInput == true,
                "Expected \(vlmType) to report visionInput in listing detail"
            )
        }
    }

    @Test("ModelDiscovery stays in sync with live LLM, VLM, Embedder registries and Flint")
    func registryDriftGuard() async throws {
        await FlintModelRegistration.register()
        let known = ModelDiscovery._testKnownModelTypes()

        for modelType in known.llm where modelType != "qwen3_5_mtp" {
            let registered = await LLMTypeRegistry.shared.contains(modelType)
            #expect(registered, "knownLLMTypes entry '\(modelType)' is not registered in LLMTypeRegistry.shared")
        }
        for modelType in known.vlm {
            let registered = await ModelDiscovery._testVLMRegistryContains(modelType)
            #expect(registered, "knownVLMTypes entry '\(modelType)' is not registered in VLMTypeRegistry.shared")
        }
        for modelType in known.embedder {
            let registered = await EmbedderTypeRegistry.shared.contains(modelType)
            #expect(
                registered,
                "knownEmbedderTypes entry '\(modelType)' is not registered in EmbedderTypeRegistry.shared"
            )
        }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let checkout = repoRoot.appendingPathComponent(".build/checkouts/mlx-swift-lm")
        guard FileManager.default.fileExists(atPath: checkout.path) else { return }

        let llmKeys = try parseRegistryKeys(
            file: checkout.appendingPathComponent("Libraries/MLXLLM/LLMModelFactory.swift"),
            enumMarker: "public enum LLMTypeRegistry"
        )
        let vlmKeys = try parseRegistryKeys(
            file: checkout.appendingPathComponent("Libraries/MLXVLM/VLMModelFactory.swift"),
            enumMarker: "public enum VLMTypeRegistry"
        )
        let embedderKeys = try parseRegistryKeys(
            file: checkout.appendingPathComponent("Libraries/MLXEmbedders/ModelFactory.swift"),
            enumMarker: "public enum EmbedderTypeRegistry"
        )

        #expect(llmKeys.count >= 50)
        #expect(vlmKeys.count >= 20)
        #expect(embedderKeys.count >= 10)
        #expect(llmKeys.subtracting(known.llm).isEmpty, "Unrecognized LLM types: \(llmKeys.subtracting(known.llm))")
        let vlmDrift = vlmKeys.subtracting(known.vlm).subtracting(["prism_hadamard_qwen35"])
        #expect(vlmDrift.isEmpty, "Unrecognized VLM types: \(vlmDrift)")
        #expect(
            embedderKeys.subtracting(known.embedder).isEmpty,
            "Unrecognized Embedder types: \(embedderKeys.subtracting(known.embedder))"
        )
    }

    // MARK: - Helpers

    private func parseRegistryKeys(file: URL, enumMarker: String) throws -> Set<String> {
        let source = try String(contentsOf: file, encoding: .utf8)
        let lines = source.components(separatedBy: .newlines)
        guard
            let enumIndex = lines.firstIndex(where: { $0.contains(enumMarker) }),
            let creatorsIndex = lines[enumIndex...].firstIndex(where: { $0.contains("creators: [") }) else
        {
            return []
        }
        var keys: Set<String> = []
        let pattern = /^\s*"([^"]+)":/
        for line in lines[(creatorsIndex + 1)...] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "]," || trimmed == "])" {
                break
            }
            if let match = line.firstMatch(of: pattern) {
                keys.insert(String(match.1))
            }
        }
        return keys
    }

    private func createTempDir() throws -> String {
        let tempDir = NSTemporaryDirectory() + "llm-test-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        return tempDir
    }
}
