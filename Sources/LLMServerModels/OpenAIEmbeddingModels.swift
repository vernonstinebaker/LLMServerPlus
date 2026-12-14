import Foundation

public extension OpenAIModels {
    enum EmbeddingInput: Codable, Sendable, Equatable {
        case single(String)
        case multiple([String])

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .single(text)
            } else {
                self = try .multiple(container.decode([String].self))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .single(text):
                try container.encode(text)
            case let .multiple(texts):
                try container.encode(texts)
            }
        }

        public var values: [String] {
            switch self {
            case let .single(text):
                [text]
            case let .multiple(texts):
                texts
            }
        }
    }

    struct EmbeddingRequest: Codable, Sendable, Equatable {
        public let model: String
        public let input: EmbeddingInput
        public let encodingFormat: String?
        public let priority: String?

        private enum CodingKeys: String, CodingKey {
            case model, input, priority
            case encodingFormat = "encoding_format"
        }

        public init(
            model: String,
            input: EmbeddingInput,
            encodingFormat: String? = nil,
            priority: String? = nil
        ) {
            self.model = model
            self.input = input
            self.encodingFormat = encodingFormat
            self.priority = priority
        }
    }

    struct EmbeddingData: Codable, Sendable, Equatable {
        public let object: String
        public let embedding: [Float]
        public let index: Int

        public init(object: String = "embedding", embedding: [Float], index: Int) {
            self.object = object
            self.embedding = embedding
            self.index = index
        }
    }

    struct EmbeddingResponse: Codable, Sendable {
        public let object: String
        public let data: [EmbeddingData]
        public let model: String
        public let usage: Usage

        public init(
            object: String = "list",
            data: [EmbeddingData],
            model: String,
            usage: Usage
        ) {
            self.object = object
            self.data = data
            self.model = model
            self.usage = usage
        }
    }

    enum ToolChoice: Codable, Sendable {
        case auto
        // swiftlint:disable:next discouraged_none_name
        case none
        case required
        case specific(ToolChoiceSpecific)

        public struct ToolChoiceSpecific: Codable, Sendable {
            public let type: String
            public let function: FunctionChoice
            public init(type: String = "function", function: FunctionChoice) {
                self.type = type
                self.function = function
            }
        }

        public struct FunctionChoice: Codable, Sendable {
            public let name: String
            public init(name: String) {
                self.name = name
            }
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            guard let str = try? container.decode(String.self) else {
                let specific = try container.decode(ToolChoiceSpecific.self)
                self = .specific(specific)
                return
            }
            switch str {
            case "auto": self = .auto
            case "none": self = .none
            case "required": self = .required
            default:
                throw DecodingError.dataCorrupted(
                    .init(codingPath: decoder.codingPath, debugDescription: "Unknown tool_choice: \(str)")
                )
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .auto: try container.encode("auto")
            case .none: try container.encode("none")
            case .required: try container.encode("required")
            case let .specific(s): try container.encode(s)
            }
        }
    }

    struct ResponseFormat: Codable, Sendable {
        public let type: String
        public init(type: String) {
            self.type = type
        }
    }
}
