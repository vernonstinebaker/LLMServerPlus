import Foundation
@testable import Inference
import Testing

@Suite("PrismHadamardManifest")
struct PrismHadamardManifestTests {
    private func configJSON(
        modelType: String = "prism_hadamard_qwen35",
        baseModelType: String = "qwen3_5",
        modules: String =
            "[{\"path\":\"model.embed_tokens\",\"block\":1024,\"embedding\":true,\"dtype\":\"float16\"}]",
        textConfig: String = "{\"model_type\":\"qwen3_5_text\"}",
        includeTextConfig: Bool = true
    ) -> Data {
        var json =
            "{\"model_type\":\"\(modelType)\",\"base_model_type\":\"\(baseModelType)\","
        json += "\"modules\":\(modules)"
        if includeTextConfig {
            json += ",\"text_config\":\(textConfig)"
        }
        json += "}"
        return Data(json.utf8)
    }

    @Test("valid v2 config decodes")
    func validConfig() throws {
        let manifest = try PrismHadamardManifest(configData: configJSON())
        #expect(manifest.modules.count == 1)
        #expect(manifest.modules[0].path == "model.embed_tokens")
        #expect(manifest.modules[0].embedding)
        #expect(!manifest.textConfigJSON.isEmpty)
    }

    @Test("wrong model_type or base_model_type is refused")
    func schemaChecks() {
        #expect(throws: PrismHadamardError.self) {
            try PrismHadamardManifest(configData: configJSON(modelType: "qwen3_5_text"))
        }
        #expect(throws: PrismHadamardError.self) {
            try PrismHadamardManifest(configData: configJSON(baseModelType: "qwen3"))
        }
    }

    @Test("unsupported block size and dtype are refused")
    func moduleChecks() {
        #expect(throws: PrismHadamardError.self) {
            try PrismHadamardManifest(
                configData: configJSON(
                    modules:
                    "[{\"path\":\"a\",\"block\":256,\"embedding\":false,\"dtype\":\"float16\"}]"
                )
            )
        }
        #expect(throws: PrismHadamardError.self) {
            try PrismHadamardManifest(
                configData: configJSON(
                    modules:
                    "[{\"path\":\"a\",\"block\":1024,\"embedding\":false,\"dtype\":\"bfloat16\"}]"
                )
            )
        }
    }

    @Test("duplicate paths and missing text_config are refused")
    func structuralChecks() {
        let duplicate =
            "[{\"path\":\"a\",\"block\":1024,\"embedding\":false,\"dtype\":\"float16\"},{\"path\":\"a\",\"block\":1024,\"embedding\":false,\"dtype\":\"float16\"}]"
        #expect(throws: PrismHadamardError.self) {
            try PrismHadamardManifest(configData: configJSON(modules: duplicate))
        }
        #expect(throws: PrismHadamardError.self) {
            try PrismHadamardManifest(configData: configJSON(includeTextConfig: false))
        }
    }
}
