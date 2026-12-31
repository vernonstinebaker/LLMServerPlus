import Foundation

public extension OpenAIModels {
    struct TopLogprob: Codable, Sendable {
        public let token: String
        public let logprob: Float
        public let bytes: [Int]?

        public init(token: String, logprob: Float, bytes: [Int]? = nil) {
            self.token = token
            self.logprob = logprob
            self.bytes = bytes
        }
    }

    struct TokenLogprob: Codable, Sendable {
        public let token: String
        public let logprob: Float
        public let bytes: [Int]?
        public let topLogprobs: [TopLogprob]

        private enum CodingKeys: String, CodingKey {
            case token, logprob, bytes
            case topLogprobs = "top_logprobs"
        }

        public init(token: String, logprob: Float, bytes: [Int]? = nil, topLogprobs: [TopLogprob]) {
            self.token = token
            self.logprob = logprob
            self.bytes = bytes
            self.topLogprobs = topLogprobs
        }
    }

    struct ChoiceLogprobs: Codable, Sendable {
        public let content: [TokenLogprob]?

        public init(content: [TokenLogprob]? = nil) {
            self.content = content
        }
    }

    struct ChatCompletionResponse: Codable, Sendable {
        public let id: String
        public let object: String
        public let created: Int64
        public let model: String
        public let choices: [Choice]
        public let usage: Usage?

        public init(
            id: String,
            object: String = "chat.completion",
            created: Int64,
            model: String,
            choices: [Choice],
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

    struct Choice: Codable, Sendable {
        public let index: Int
        public let message: ChatMessage
        public let finishReason: String?
        public let logprobs: ChoiceLogprobs?

        private enum CodingKeys: String, CodingKey {
            case index, message, logprobs
            case finishReason = "finish_reason"
        }

        public init(index: Int, message: ChatMessage, finishReason: String? = nil, logprobs: ChoiceLogprobs? = nil) {
            self.index = index
            self.message = message
            self.finishReason = finishReason
            self.logprobs = logprobs
        }
    }

    struct PromptTokensDetails: Codable, Sendable {
        public let cachedTokens: Int

        private enum CodingKeys: String, CodingKey {
            case cachedTokens = "cached_tokens"
        }

        public init(cachedTokens: Int) {
            self.cachedTokens = cachedTokens
        }
    }

    struct Usage: Codable, Sendable {
        public typealias PromptTokensDetails = OpenAIModels.PromptTokensDetails

        public let promptTokens: Int
        public let completionTokens: Int
        public let totalTokens: Int
        public let xLoopDetected: Bool?
        public let xQueueWaitMs: Double?
        public let xRejectedToolCalls: Int?
        public let promptTokensDetails: PromptTokensDetails?

        private enum CodingKeys: String, CodingKey {
            case promptTokens = "prompt_tokens"
            case completionTokens = "completion_tokens"
            case totalTokens = "total_tokens"
            case xLoopDetected = "x_loop_detected"
            case xQueueWaitMs = "x_queue_wait_ms"
            case xRejectedToolCalls = "x_rejected_tool_calls"
            case promptTokensDetails = "prompt_tokens_details"
        }

        public init(
            promptTokens: Int,
            completionTokens: Int,
            totalTokens: Int,
            xLoopDetected: Bool? = nil,
            xQueueWaitMs: Double? = nil,
            xRejectedToolCalls: Int? = nil,
            promptTokensDetails: PromptTokensDetails? = nil
        ) {
            self.promptTokens = promptTokens
            self.completionTokens = completionTokens
            self.totalTokens = totalTokens
            self.xLoopDetected = xLoopDetected
            self.xQueueWaitMs = xQueueWaitMs
            self.xRejectedToolCalls = xRejectedToolCalls
            self.promptTokensDetails = promptTokensDetails
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(promptTokens, forKey: .promptTokens)
            try container.encode(completionTokens, forKey: .completionTokens)
            try container.encode(totalTokens, forKey: .totalTokens)
            try container.encodeIfPresent(xLoopDetected, forKey: .xLoopDetected)
            try container.encodeIfPresent(xQueueWaitMs, forKey: .xQueueWaitMs)
            try container.encodeIfPresent(xRejectedToolCalls, forKey: .xRejectedToolCalls)
            try container.encodeIfPresent(promptTokensDetails, forKey: .promptTokensDetails)
        }
    }

    struct ModelsResponse: Codable, Sendable {
        public let object: String
        public let data: [ModelEntry]
        public init(object: String = "list", data: [ModelEntry]) {
            self.object = object
            self.data = data
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            object = try (c.decodeIfPresent(String.self, forKey: .object)) ?? "list"
            data = try c.decode([ModelEntry].self, forKey: .data)
        }
    }

    struct ModelEntry: Codable, Sendable {
        public let id: String
        public let object: String
        public let created: Int64
        public let ownedBy: String
        public let contextLength: Int64?
        public let capabilities: ModelCapabilities?

        private enum CodingKeys: String, CodingKey {
            case id, object, created
            case ownedBy = "owned_by"
            case contextLength = "context_length"
            case capabilities
            case limit
        }

        private struct ModelLimit: Decodable {
            let context: Int64?
        }

        public init(
            id: String,
            object: String = "model",
            created: Int64 = 0,
            ownedBy: String = "llmserverplus",
            contextLength: Int64? = nil,
            capabilities: ModelCapabilities? = nil
        ) {
            self.id = id
            self.object = object
            self.created = created
            self.ownedBy = ownedBy
            self.contextLength = contextLength
            self.capabilities = capabilities
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            object = try (c.decodeIfPresent(String.self, forKey: .object)) ?? "model"
            created = try (c.decodeIfPresent(Int64.self, forKey: .created)) ?? 0
            ownedBy = try (c.decodeIfPresent(String.self, forKey: .ownedBy)) ?? "unknown"
            let directLength = try c.decodeIfPresent(Int64.self, forKey: .contextLength)
            let limit = (try? c.decodeIfPresent(ModelLimit.self, forKey: .limit)).flatMap(\.self)
            contextLength = directLength ?? limit?.context
            capabilities = (try? c.decodeIfPresent(ModelCapabilities.self, forKey: .capabilities))
                .flatMap(\.self)
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(object, forKey: .object)
            try c.encode(created, forKey: .created)
            try c.encode(ownedBy, forKey: .ownedBy)
            try c.encodeIfPresent(contextLength, forKey: .contextLength)
            try c.encodeIfPresent(capabilities, forKey: .capabilities)
        }
    }
}
