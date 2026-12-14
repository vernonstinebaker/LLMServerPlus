import Foundation

public extension OpenAIModels {
    struct ChatCompletionChunk: Codable, Sendable {
        public let id: String
        public let object: String
        public let created: Int64
        public let model: String
        public let choices: [ChunkChoice]
        public let usage: Usage?

        private enum CodingKeys: String, CodingKey {
            case id, object, created, model, choices, usage
        }

        public init(
            id: String,
            object: String = "chat.completion.chunk",
            created: Int64,
            model: String,
            choices: [ChunkChoice],
            usage: Usage? = nil
        ) {
            self.id = id
            self.object = object
            self.created = created
            self.model = model
            self.choices = choices
            self.usage = usage
        }
    }

    /// Streaming-specific chunk shapes. Upstream OpenAI-compatible SSE emits
    /// tool-call fragments where `id`, `type`, and `function.name` appear only
    /// on the first fragment and every entry carries an `index`; decoding such
    /// fragments through the final `ToolCall` DTO drops them, so incremental
    /// data is decoded through these optional-field types instead.
    struct StreamToolCall: Codable, Sendable {
        public let index: Int?
        public let id: String?
        public let type: String?
        public let function: StreamFunction?

        private enum CodingKeys: String, CodingKey {
            case index, id, type, function
        }
    }

    struct StreamFunction: Codable, Sendable {
        public let name: String?
        public let arguments: String?

        private enum CodingKeys: String, CodingKey {
            case name, arguments
        }
    }

    struct StreamDelta: Codable, Sendable {
        public let role: String?
        public let content: String?
        public let reasoningContent: String?
        public let toolCalls: [StreamToolCall]?

        private enum CodingKeys: String, CodingKey {
            case role, content
            case reasoningContent = "reasoning_content"
            case toolCalls = "tool_calls"
        }
    }

    struct StreamChunkChoice: Codable, Sendable {
        public let index: Int?
        public let delta: StreamDelta
        public let finishReason: String?

        private enum CodingKeys: String, CodingKey {
            case index, delta
            case finishReason = "finish_reason"
        }
    }

    struct StreamChunk: Codable, Sendable {
        public let id: String?
        public let created: Int64?
        public let model: String?
        public let choices: [StreamChunkChoice]?
        public let usage: Usage?

        private enum CodingKeys: String, CodingKey {
            case id, created, model, choices, usage
        }
    }

    struct ChunkChoice: Codable, Sendable {
        public let index: Int
        public let delta: Delta
        public let finishReason: String?
        public let logprobs: ChoiceLogprobs?

        private enum CodingKeys: String, CodingKey {
            case index, delta, logprobs
            case finishReason = "finish_reason"
        }

        public init(index: Int, delta: Delta, finishReason: String? = nil, logprobs: ChoiceLogprobs? = nil) {
            self.index = index
            self.delta = delta
            self.finishReason = finishReason
            self.logprobs = logprobs
        }
    }

    struct Delta: Codable, Sendable {
        public let role: String?
        public let content: String?
        public let reasoningContent: String?
        public let toolCalls: [ToolCall]?

        private enum CodingKeys: String, CodingKey {
            case role, content
            case reasoningContent = "reasoning_content"
            case toolCalls = "tool_calls"
        }

        public init(
            role: String? = nil,
            content: String? = nil,
            reasoningContent: String? = nil,
            toolCalls: [ToolCall]? = nil
        ) {
            self.role = role
            self.content = content
            self.reasoningContent = reasoningContent
            self.toolCalls = toolCalls
        }
    }
}
