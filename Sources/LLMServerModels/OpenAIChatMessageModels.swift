import Foundation

public extension OpenAIModels {
    struct ChatMessage: Codable, Sendable {
        public let role: String
        public let content: MessageContent?
        public let name: String?
        public let toolCalls: [ToolCall]?
        public let toolCallId: String?
        public let reasoningContent: String?

        private enum CodingKeys: String, CodingKey {
            case role, content, name
            case toolCalls = "tool_calls"
            case toolCallId = "tool_call_id"
            case reasoningContent = "reasoning_content"
        }

        public init(
            role: String,
            content: MessageContent? = nil,
            name: String? = nil,
            toolCalls: [ToolCall]? = nil,
            toolCallId: String? = nil,
            reasoningContent: String? = nil
        ) {
            self.role = role
            self.content = content
            self.name = name
            self.toolCalls = toolCalls
            self.toolCallId = toolCallId
            self.reasoningContent = reasoningContent
        }
    }

    enum MessageContent: Codable, Sendable {
        case text(String)
        case parts([ContentPart])

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .text(text)
            } else {
                self = try .parts(container.decode([ContentPart].self))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .text(text):
                try container.encode(text)
            case let .parts(parts):
                try container.encode(parts)
            }
        }
    }

    struct ContentPart: Codable, Sendable {
        public let type: String
        public let text: String?
        public let imageUrl: ImageURL?
        public let videoUrl: VideoURL?

        private enum CodingKeys: String, CodingKey {
            case type, text
            case imageUrl = "image_url"
            case videoUrl = "video_url"
        }

        public init(
            type: String,
            text: String? = nil,
            imageUrl: ImageURL? = nil,
            videoUrl: VideoURL? = nil
        ) {
            self.type = type
            self.text = text
            self.imageUrl = imageUrl
            self.videoUrl = videoUrl
        }
    }

    struct ImageURL: Codable, Sendable {
        public let url: String
        public init(url: String) {
            self.url = url
        }
    }

    struct VideoURL: Codable, Sendable {
        public let url: String
        public init(url: String) {
            self.url = url
        }
    }

    struct ToolDefinition: Codable, Sendable {
        public let type: String
        public let function: FunctionDef
        public init(type: String = "function", function: FunctionDef) {
            self.type = type
            self.function = function
        }
    }

    struct FunctionDef: Codable, Sendable {
        public let name: String
        public let description: String?
        public let parameters: JSONValue?

        public init(name: String, description: String? = nil, parameters: JSONValue? = nil) {
            self.name = name
            self.description = description
            self.parameters = parameters
        }
    }

    struct ToolCall: Codable, Sendable {
        public let index: Int?
        public let id: String
        public let type: String
        public let function: FunctionCall

        private enum CodingKeys: String, CodingKey {
            case id, type, function, index
        }

        public init(index: Int? = nil, id: String, type: String = "function", function: FunctionCall) {
            self.index = index
            self.id = id
            self.type = type
            self.function = function
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            index = try container.decodeIfPresent(Int.self, forKey: .index)
            id = try container.decode(String.self, forKey: .id)
            type = try container.decode(String.self, forKey: .type)
            function = try container.decode(FunctionCall.self, forKey: .function)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(index, forKey: .index)
            try container.encode(id, forKey: .id)
            try container.encode(type, forKey: .type)
            try container.encode(function, forKey: .function)
        }
    }

    struct FunctionCall: Codable, Sendable {
        public let name: String
        public let arguments: String
        public init(name: String, arguments: String) {
            self.name = name
            self.arguments = arguments
        }
    }
}
