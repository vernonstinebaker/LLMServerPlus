import Foundation
@testable import Inference
import MLXLLM
import MLXLMCommon
import Testing

@Suite("PrismHadamardModel")
struct PrismHadamardModelTests {
    @Test("registration resolves prism_hadamard_qwen35 to the wrapper model")
    func registrationResolvesModelType() async throws {
        await PrismHadamardModelRegistration.registerTextModel()
        let contains = await LLMModelFactory.shared.typeRegistry.contains(
            PrismHadamardManifest.modelType
        )
        #expect(contains)

        let config =
            "{\"model_type\":\"prism_hadamard_qwen35\",\"base_model_type\":\"qwen3_5\","
                + "\"modules\":[{\"path\":\"model.embed_tokens\",\"block\":1024,\"embedding\":true,\"dtype\":\"float16\"}],"
                + "\"text_config\":{\"model_type\":\"qwen3_5_text\"}}"
        let model = try await LLMModelFactory.shared.typeRegistry.createModel(
            configuration: Data(config.utf8), modelType: PrismHadamardManifest.modelType
        )
        #expect(model is PrismHadamardQwen35TextModel)
    }

    @Test("prism packs route to the text path despite vision hints")
    func prismPacksRouteToTextPath() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-routing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let config =
            "{\"model_type\":\"prism_hadamard_qwen35\",\"vision_config\":{},\"image_token_id\":151655}"
        try Data(config.utf8).write(to: directory.appendingPathComponent("config.json"))
        let preprocessor = "{\"image_mean\":[0.5,0.5,0.5]}"
        try Data(preprocessor.utf8).write(
            to: directory.appendingPathComponent("preprocessor_config.json")
        )

        #expect(isVisionModel(at: directory) == false)

        let other =
            "{\"model_type\":\"qwen3_5\",\"vision_config\":{},\"image_token_id\":151655}"
        try Data(other.utf8).write(to: directory.appendingPathComponent("config.json"))
        #expect(isVisionModel(at: directory) == true)
    }
}
