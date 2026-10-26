import Foundation
import MLXLLM
import MLXLMCommon

/// Registers the RecursiveSI Flint model type with the vMLX LLM type registry.
///
/// vMLX ships `FlintModel` but does not register it in `LLMTypeRegistry.shared`.
public enum FlintModelRegistration {
    public static func register() async {
        await LLMTypeRegistry.shared.registerModelType(
            "flint",
            creator: { data in
                let config = try JSONDecoder.json5().decode(FlintConfiguration.self, from: data)
                return FlintModel(config)
            }
        )
    }
}
