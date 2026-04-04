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

    public enum ContentBlock: Codable, Sendable {
        case text(TextBlock)
        case toolUse(ToolUseBlock)
        case toolResult(ToolResultBlock)
        case unknown(type: String)

        public struct TextBlock: Codable, Sendable {
            public let type: String
            public let text: String
            public init(type: String = "text", text: String) {
                self.type = type
                self.text = text
            }
        }

        public struct ToolUseBlock: Codable, Sendable {
            public let type: String
            public let id: String
            public let name: String
            public let input: JSONValue

            public init(type: String = "tool_use", id: String, name: String, input: JSONValue) {
                self.type = type
                self.id = id
                self.name = name
                self.input = input
            }
        }

        public struct ToolResultBlock: Codable, Sendable {
            public let type: String
            public let toolUseId: String
            public let content: String?

            private enum CodingKeys: String, CodingKey {
                case type, content
                case toolUseId = "tool_use_id"
            }

            public init(type: String = "tool_result", toolUseId: String, content: String? = nil) {
                self.type = type
                self.toolUseId = toolUseId
                self.content = content
            }
        }

        private struct DynamicCodingKey: CodingKey {
            let stringValue: String
            let intValue: Int? = nil
            init?(stringValue: String) {
                self.stringValue = stringValue
            }

            init?(intValue: Int) {
                stringValue = "\(intValue)"
            }
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: DynamicCodingKey.self)
            guard
                let typeKey = DynamicCodingKey(stringValue: "type"),
                let type = try container.decodeIfPresent(String.self, forKey: typeKey) else
            {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: decoder.codingPath,
                    debugDescription: "Missing type"
                ))
            }
            switch type {
            case "text":
                self = try .text(TextBlock(from: decoder))
            case "tool_use":
                self = try .toolUse(ToolUseBlock(from: decoder))
            case "tool_result":
                self = try .toolResult(ToolResultBlock(from: decoder))
            default:
                self = .unknown(type: type)
            }
        }

        public func encode(to encoder: any Encoder) throws {
            switch self {
            case let .text(b): try b.encode(to: encoder)
            case let .toolUse(b): try b.encode(to: encoder)
            case let .toolResult(b): try b.encode(to: encoder)
            case .unknown: break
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

    public struct MessagesResponse: Codable, Sendable {
        public let id: String
        public let type: String
        public let role: String
        public let content: [ContentBlock]
        public let model: String
        public let stopReason: String?
        public let stopSequence: String?
        public let usage: Usage

        private enum CodingKeys: String, CodingKey {
            case id, type, role, content, model, usage
            case stopReason = "stop_reason"
            case stopSequence = "stop_sequence"
        }

        public init(
            id: String,
            type: String = "message",
            role: String = "assistant",
            content: [ContentBlock],
            model: String,
            stopReason: String? = nil,
            stopSequence: String? = nil,
            usage: Usage
        ) {
            self.id = id
            self.type = type
            self.role = role
            self.content = content
            self.model = model
            self.stopReason = stopReason
            self.stopSequence = stopSequence
            self.usage = usage
        }
    }

    public struct Usage: Codable, Sendable {
        public let inputTokens: Int
        public let outputTokens: Int
        public let cacheCreationInputTokens: Int?
        public let cacheReadInputTokens: Int?

        private enum CodingKeys: String, CodingKey {
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
            case cacheCreationInputTokens = "cache_creation_input_tokens"
            case cacheReadInputTokens = "cache_read_input_tokens"
        }

        public init(
            inputTokens: Int,
            outputTokens: Int,
            cacheCreationInputTokens: Int? = nil,
            cacheReadInputTokens: Int? = nil
        ) {
            self.inputTokens = inputTokens
            self.outputTokens = outputTokens
            self.cacheCreationInputTokens = cacheCreationInputTokens
            self.cacheReadInputTokens = cacheReadInputTokens
        }
    }

    public enum StreamEvent: Codable, Sendable {
        case messageStart(MessageStartEvent)
        case contentBlockStart(ContentBlockStartEvent)
        case contentBlockDelta(ContentBlockDeltaEvent)
        case contentBlockStop(ContentBlockStopEvent)
        case messageDelta(MessageDeltaEvent)
        case messageStop
        case ping
        case error(ErrorEvent)

        public struct MessageStartEvent: Codable, Sendable {
            public let type: String
            public let message: MessagesResponse

            public init(type: String, message: MessagesResponse) {
                self.type = type
                self.message = message
            }
        }

        public struct ContentBlockStartEvent: Codable, Sendable {
            public let type: String
            public let index: Int
            public let contentBlock: ContentBlock

            private enum CodingKeys: String, CodingKey {
                case type, index
                case contentBlock = "content_block"
            }

            public init(type: String, index: Int, contentBlock: ContentBlock) {
                self.type = type
                self.index = index
                self.contentBlock = contentBlock
            }
        }

        public struct ContentBlockDeltaEvent: Codable, Sendable {
            public let type: String
            public let index: Int
            public let delta: Delta

            public init(type: String, index: Int, delta: Delta) {
                self.type = type
                self.index = index
                self.delta = delta
            }

            public struct Delta: Codable, Sendable {
                public let type: String
                public let text: String?
                public let partialJson: String?

                private enum CodingKeys: String, CodingKey {
                    case type, text
                    case partialJson = "partial_json"
                }

                public init(type: String, text: String? = nil, partialJson: String? = nil) {
                    self.type = type
                    self.text = text
                    self.partialJson = partialJson
                }
            }
        }

        public struct ContentBlockStopEvent: Codable, Sendable {
            public let type: String
            public let index: Int

            public init(type: String, index: Int) {
                self.type = type
                self.index = index
            }
        }

        public struct MessageDeltaEvent: Codable, Sendable {
            public let type: String
            public let delta: Delta
            public let usage: Usage?

            public init(type: String, delta: Delta, usage: Usage? = nil) {
                self.type = type
                self.delta = delta
                self.usage = usage
            }

            public struct Delta: Codable, Sendable {
                public let stopReason: String?
                public let stopSequence: String?

                private enum CodingKeys: String, CodingKey {
                    case stopReason = "stop_reason"
                    case stopSequence = "stop_sequence"
                }

                public init(stopReason: String? = nil, stopSequence: String? = nil) {
                    self.stopReason = stopReason
                    self.stopSequence = stopSequence
                }
            }
        }

        public struct ErrorEvent: Codable, Sendable {
            public let type: String
            public let error: ErrorDetail

            public init(type: String, error: ErrorDetail) {
                self.type = type
                self.error = error
            }

            public struct ErrorDetail: Codable, Sendable {
                public let type: String
                public let message: String

                public init(type: String, message: String) {
                    self.type = type
                    self.message = message
                }
            }
        }
    }
}
