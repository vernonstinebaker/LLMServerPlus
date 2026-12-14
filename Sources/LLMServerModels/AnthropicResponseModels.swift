import Foundation

public extension AnthropicModels {
    struct TextBlock: Codable, Sendable {
        public let type: String
        public let text: String
        public init(type: String = "text", text: String) {
            self.type = type
            self.text = text
        }
    }

    struct ToolUseBlock: Codable, Sendable {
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

    struct ToolResultBlock: Codable, Sendable {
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

    enum ContentBlock: Codable, Sendable {
        public typealias TextBlock = AnthropicModels.TextBlock
        public typealias ToolUseBlock = AnthropicModels.ToolUseBlock
        public typealias ToolResultBlock = AnthropicModels.ToolResultBlock

        case text(TextBlock)
        case toolUse(ToolUseBlock)
        case toolResult(ToolResultBlock)
        case unknown(type: String)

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

    struct MessagesResponse: Codable, Sendable {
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

    struct Usage: Codable, Sendable {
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
}
