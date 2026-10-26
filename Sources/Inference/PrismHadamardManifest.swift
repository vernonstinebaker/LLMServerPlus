import Foundation

public struct PrismHadamardPackModule: Codable, Equatable, Sendable {
    public let path: String
    public let block: Int
    public let embedding: Bool
    public let dtype: String

    public init(path: String, block: Int, embedding: Bool, dtype: String) {
        self.path = path
        self.block = block
        self.embedding = embedding
        self.dtype = dtype
    }
}

public enum PrismHadamardError: Error, Equatable, CustomStringConvertible {
    case unsupportedModelSchema(String)
    case invalidManifest(String)

    public var description: String {
        switch self {
        case let .unsupportedModelSchema(detail):
            "Prism Hadamard pack refused: \(detail)"
        case let .invalidManifest(detail):
            "Prism Hadamard manifest invalid: \(detail)"
        }
    }
}

public struct PrismHadamardManifest: Equatable, Sendable {
    public static let modelType = "prism_hadamard_qwen35"
    public static let requiredBaseModelType = "qwen3_5"
    public static let checkpointNamespace = "language_model."
    public static let supportedBlocks: Set<Int> = [512, 1024, 2048, 4096]
    public static let supportedDTypes: Set<String> = ["float16"]

    public let modules: [PrismHadamardPackModule]
    public let textConfigJSON: Data

    public init(configData: Data) throws {
        let object = try JSONSerialization.jsonObject(with: configData)
        guard let config = object as? [String: Any] else {
            throw PrismHadamardError.unsupportedModelSchema("config.json is not an object")
        }
        guard config["model_type"] as? String == Self.modelType else {
            throw PrismHadamardError.unsupportedModelSchema("model_type mismatch")
        }
        guard config["base_model_type"] as? String == Self.requiredBaseModelType else {
            throw PrismHadamardError.unsupportedModelSchema("base_model_type mismatch")
        }
        guard let modulesJSON = config["modules"] as? [[String: Any]] else {
            throw PrismHadamardError.invalidManifest("modules missing")
        }
        guard !modulesJSON.isEmpty else {
            throw PrismHadamardError.invalidManifest("modules empty")
        }
        guard let textConfig = config["text_config"] else {
            throw PrismHadamardError.invalidManifest("text_config missing")
        }

        var seen = Set<String>()
        var modules: [PrismHadamardPackModule] = []
        for record in modulesJSON {
            let decoder = try JSONSerialization.data(withJSONObject: record)
            let module = try JSONDecoder().decode(PrismHadamardPackModule.self, from: decoder)
            guard !seen.contains(module.path) else {
                throw PrismHadamardError.invalidManifest("duplicate packed module \(module.path)")
            }
            seen.insert(module.path)
            guard module.block == 0 || Self.supportedBlocks.contains(module.block) else {
                throw PrismHadamardError.invalidManifest(
                    "unsupported Hadamard block size \(module.block)"
                )
            }
            guard Self.supportedDTypes.contains(module.dtype) else {
                throw PrismHadamardError.invalidManifest(
                    "unsupported activation dtype \(module.dtype)"
                )
            }
            modules.append(module)
        }

        self.modules = modules
        textConfigJSON = try JSONSerialization.data(withJSONObject: textConfig)
    }
}
