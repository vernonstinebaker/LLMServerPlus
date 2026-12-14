import Foundation

public enum AnthropicModels {
    public struct MessagesRequest: Codable, Sendable {
        public let model: String
        public let maxTokens: Int
        public let messages: [Message]
        public let system: SystemContent?
        public let stream: Bool?
        public let temperature: Double?
        public let topP: Double?
        public let topK: Int?
        public let stopSequences: [String]?
        public let tools: [ToolDefinition]?
        public let toolChoice: ToolChoice?

        private enum CodingKeys: String, CodingKey {
            case model, messages, system, stream, temperature, tools
            case maxTokens = "max_tokens"
            case topP = "top_p"
            case topK = "top_k"
            case stopSequences = "stop_sequences"
            case toolChoice = "tool_choice"
        }

        public init(
            model: String,
            maxTokens: Int,
            messages: [Message],
            system: SystemContent? = nil,
            stream: Bool? = nil,
            temperature: Double? = nil,
            topP: Double? = nil,
            topK: Int? = nil,
            stopSequences: [String]? = nil,
            tools: [ToolDefinition]? = nil,
            toolChoice: ToolChoice? = nil
        ) {
            self.model = model
            self.maxTokens = maxTokens
            self.messages = messages
            self.system = system
            self.stream = stream
            self.temperature = temperature
            self.topP = topP
            self.topK = topK
            self.stopSequences = stopSequences
            self.tools = tools
            self.toolChoice = toolChoice
        }
    }

    public enum SystemContent: Codable, Sendable {
        case text(String)
        case blocks([SystemBlock])

        public struct SystemBlock: Codable, Sendable {
            public let type: String
            public let text: String
            public init(type: String = "text", text: String) {
                self.type = type
                self.text = text
            }
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .text(text)
            } else {
                let blocks = try container.decode([SystemBlock].self)
                self = .blocks(blocks)
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .text(text):
                try container.encode(text)
            case let .blocks(blocks):
                try container.encode(blocks)
            }
        }
    }

    public struct Message: Codable, Sendable {
        public let role: String
        public let content: MessageContent

        public init(role: String, content: MessageContent) {
            self.role = role
            self.content = content
        }
    }

    public enum MessageContent: Codable, Sendable {
        case text(String)
        case blocks([ContentBlock])

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .text(text)
            } else {
                let blocks = try container.decode([ContentBlock].self)
                self = .blocks(blocks)
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .text(text):
                try container.encode(text)
            case let .blocks(blocks):
                try container.encode(blocks)
            }
        }
    }

    public struct ToolDefinition: Codable, Sendable {
        public let name: String
        public let description: String?
        public let inputSchema: JSONValue

        private enum CodingKeys: String, CodingKey {
            case name, description
            case inputSchema = "input_schema"
        }

        public init(name: String, description: String? = nil, inputSchema: JSONValue) {
            self.name = name
            self.description = description
            self.inputSchema = inputSchema
        }
    }

    public enum ToolChoice: Codable, Sendable {
        case auto
        case any
        // swiftlint:disable:next discouraged_none_name
        case none
        case specific(SpecificToolChoice)

        public struct SpecificToolChoice: Codable, Sendable {
            public let type: String
            public let name: String
            public init(type: String = "tool", name: String) {
                self.type = type
                self.name = name
            }
        }

        private enum TypeKey: String, CodingKey { case type }

        public init(from decoder: any Decoder) throws {
            struct TypeHolder: Decodable { let type: String }
            let holder = try TypeHolder(from: decoder)
            switch holder.type {
            case "auto": self = .auto
            case "any": self = .any
            case "none": self = .none
            case "tool": self = try .specific(SpecificToolChoice(from: decoder))
            default:
                throw DecodingError.dataCorrupted(
                    .init(codingPath: decoder.codingPath, debugDescription: "Unknown tool_choice type: \(holder.type)")
                )
            }
        }

        public func encode(to encoder: any Encoder) throws {
            switch self {
            case .auto:
                var c = encoder.container(keyedBy: TypeKey.self)
                try c.encode("auto", forKey: .type)
            case .any:
                var c = encoder.container(keyedBy: TypeKey.self)
                try c.encode("any", forKey: .type)
            case .none:
                var c = encoder.container(keyedBy: TypeKey.self)
                try c.encode("none", forKey: .type)
            case let .specific(s):
                try s.encode(to: encoder)
            }
        }
    }
}
