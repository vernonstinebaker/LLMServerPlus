import Foundation
import MLXLLM
import MLXLMCommon

public enum PrismHadamardModelRegistration {
    public static let modelType = PrismHadamardManifest.modelType

    public static func registerTextModel() async {
        await LLMModelFactory.shared.typeRegistry.registerModelType(modelType) { configData in
            try PrismHadamardQwen35TextModel(configData: configData)
        }
    }
}
