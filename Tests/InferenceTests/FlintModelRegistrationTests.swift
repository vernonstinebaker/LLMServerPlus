import Foundation
import Inference
import MLXLLM
import MLXLMCommon
import Testing

struct FlintModelRegistrationTests {
    private let flintConfig = """
    {"model_type":"flint","hidden_size":64,"num_hidden_layers":2,
    "intermediate_size":128,"num_attention_heads":4,"num_key_value_heads":2,
    "head_dim":16,"num_experts":4,"num_experts_per_tok":2,
    "moe_intermediate_size":32,"shared_expert_intermediate_size":32,
    "sliding_window":16,"rms_norm_eps":1e-6,"vocab_size":128,"rope_theta":10000,
    "mlp_only_layers":[1],"layer_types":["full_attention","sliding_attention"],
    "tie_word_embeddings":false}
    """

    @Test("decodes a Flint configuration")
    func decodesFlintConfiguration() throws {
        let config = try JSONDecoder.json5().decode(
            FlintConfiguration.self, from: Data(flintConfig.utf8)
        )
        #expect(config.modelType == "flint")
        #expect(config.hiddenSize == 64)
        #expect(config.layerTypes == ["full_attention", "sliding_attention"])
    }

    @Test("registration builds a FlintModel for the flint model type")
    func registersFlintModelType() async throws {
        await FlintModelRegistration.register()

        let model = try await LLMTypeRegistry.shared.createModel(
            configuration: Data(flintConfig.utf8), modelType: "flint"
        )
        #expect(model is FlintModel)
    }
}
