import Foundation

public enum OpenAIModels {
    public struct ChatCompletionRequest: Codable, Sendable {
        public var model: String
        public let messages: [ChatMessage]
        public let sessionId: String?
        public let maxTokens: Int?
        public let temperature: Double?
        public let topP: Double?
        public let topK: Int?
        public let minP: Double?
        public var stream: Bool?
        public let stop: [String]?
        public let tools: [ToolDefinition]?
        public let toolChoice: ToolChoice?
        public let responseFormat: ResponseFormat?
        public let includeReasoning: Bool?
        public let repetitionPenalty: Double?
        public let presencePenalty: Double?
        public let frequencyPenalty: Double?
        public let draftModel: String?
        public let numDraftTokens: Int?
        public let draftStrategy: String?
        public let drafterPath: String?
        public let blockSize: Int?
        public let branchingBudget: Int?
        public let logprobs: Bool?
        public let topLogprobs: Int?
        public let thinkingBudget: Int?
        public let reasoningEffort: String?
        public let user: String?
        /// Inbound `x-opencode-session`, transport metadata forwarded to
        /// remote providers; deliberately absent from `CodingKeys`.
        public var forwardedSessionID: String?

        private enum CodingKeys: String, CodingKey {
            case model, messages, temperature, stream, stop, tools, logprobs, user
            case maxTokens = "max_tokens"
            case sessionId = "session_id"
            case topP = "top_p"
            case topK = "top_k"
            case minP = "min_p"
            case toolChoice = "tool_choice"
            case responseFormat = "response_format"
            case includeReasoning = "include_reasoning"
            case repetitionPenalty = "repetition_penalty"
            case presencePenalty = "presence_penalty"
            case frequencyPenalty = "frequency_penalty"
            case draftModel = "draft_model"
            case numDraftTokens = "num_draft_tokens"
            case draftStrategy = "draft_strategy"
            case drafterPath = "drafter_path"
            case blockSize = "block_size"
            case branchingBudget = "branching_budget"
            case topLogprobs = "top_logprobs"
            case thinkingBudget = "thinking_budget"
            case reasoningEffort = "reasoning_effort"
        }

        private enum AlternateCodingKeys: String, CodingKey {
            case maxCompletionTokens = "max_completion_tokens"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let alternateContainer = try decoder.container(keyedBy: AlternateCodingKeys.self)
            model = try container.decode(String.self, forKey: .model)
            messages = try container.decode([ChatMessage].self, forKey: .messages)
            sessionId = try container.decodeIfPresent(String.self, forKey: .sessionId)
            maxTokens = try container.decodeIfPresent(Int.self, forKey: .maxTokens)
                ?? alternateContainer.decodeIfPresent(Int.self, forKey: .maxCompletionTokens)
            temperature = try container.decodeIfPresent(Double.self, forKey: .temperature)
            topP = try container.decodeIfPresent(Double.self, forKey: .topP)
            topK = try container.decodeIfPresent(Int.self, forKey: .topK)
            minP = try container.decodeIfPresent(Double.self, forKey: .minP)
            stream = try container.decodeIfPresent(Bool.self, forKey: .stream)
            tools = try container.decodeIfPresent([ToolDefinition].self, forKey: .tools)
            toolChoice = try container.decodeIfPresent(ToolChoice.self, forKey: .toolChoice)
            responseFormat = try container.decodeIfPresent(ResponseFormat.self, forKey: .responseFormat)
            includeReasoning = try container.decodeIfPresent(Bool.self, forKey: .includeReasoning)
            repetitionPenalty = try container.decodeIfPresent(Double.self, forKey: .repetitionPenalty)
            presencePenalty = try container.decodeIfPresent(Double.self, forKey: .presencePenalty)
            frequencyPenalty = try container.decodeIfPresent(Double.self, forKey: .frequencyPenalty)
            draftModel = try container.decodeIfPresent(String.self, forKey: .draftModel)
            numDraftTokens = try container.decodeIfPresent(Int.self, forKey: .numDraftTokens)
            draftStrategy = try container.decodeIfPresent(String.self, forKey: .draftStrategy)
            drafterPath = try container.decodeIfPresent(String.self, forKey: .drafterPath)
            blockSize = try container.decodeIfPresent(Int.self, forKey: .blockSize)
            branchingBudget = try container.decodeIfPresent(Int.self, forKey: .branchingBudget)
            logprobs = try container.decodeIfPresent(Bool.self, forKey: .logprobs)
            topLogprobs = try container.decodeIfPresent(Int.self, forKey: .topLogprobs)
            thinkingBudget = try container.decodeIfPresent(Int.self, forKey: .thinkingBudget)
            reasoningEffort = try container.decodeIfPresent(String.self, forKey: .reasoningEffort)
            user = try container.decodeIfPresent(String.self, forKey: .user)

            if let stops = try? container.decode([String].self, forKey: .stop) {
                stop = stops
            } else if let stopString = try? container.decode(String.self, forKey: .stop) {
                stop = [stopString]
            } else {
                stop = nil
            }
            forwardedSessionID = nil
        }

        public init(
            model: String,
            messages: [ChatMessage],
            sessionId: String? = nil,
            maxTokens: Int? = nil,
            temperature: Double? = nil,
            topP: Double? = nil,
            topK: Int? = nil,
            minP: Double? = nil,
            stream: Bool? = nil,
            stop: [String]? = nil,
            tools: [ToolDefinition]? = nil,
            toolChoice: ToolChoice? = nil,
            responseFormat: ResponseFormat? = nil,
            includeReasoning: Bool? = nil,
            repetitionPenalty: Double? = nil,
            presencePenalty: Double? = nil,
            frequencyPenalty: Double? = nil,
            draftModel: String? = nil,
            numDraftTokens: Int? = nil,
            draftStrategy: String? = nil,
            drafterPath: String? = nil,
            blockSize: Int? = nil,
            branchingBudget: Int? = nil,
            logprobs: Bool? = nil,
            topLogprobs: Int? = nil,
            thinkingBudget: Int? = nil,
            reasoningEffort: String? = nil,
            user: String? = nil,
            forwardedSessionID: String? = nil
        ) {
            self.model = model
            self.messages = messages
            self.sessionId = sessionId
            self.maxTokens = maxTokens
            self.temperature = temperature
            self.topP = topP
            self.topK = topK
            self.minP = minP
            self.stream = stream
            self.stop = stop
            self.tools = tools
            self.toolChoice = toolChoice
            self.responseFormat = responseFormat
            self.includeReasoning = includeReasoning
            self.repetitionPenalty = repetitionPenalty
            self.presencePenalty = presencePenalty
            self.frequencyPenalty = frequencyPenalty
            self.draftModel = draftModel
            self.numDraftTokens = numDraftTokens
            self.draftStrategy = draftStrategy
            self.drafterPath = drafterPath
            self.blockSize = blockSize
            self.branchingBudget = branchingBudget
            self.logprobs = logprobs
            self.topLogprobs = topLogprobs
            self.thinkingBudget = thinkingBudget
            self.reasoningEffort = reasoningEffort
            self.user = user
            self.forwardedSessionID = forwardedSessionID
        }

        public func with(model newModel: String) -> ChatCompletionRequest {
            var copy = self
            copy.model = newModel
            return copy
        }

        public func with(forwardedSessionID newSessionID: String?) -> ChatCompletionRequest {
            var copy = self
            copy.forwardedSessionID = newSessionID
            return copy
        }

        public func with(stream newStream: Bool) -> ChatCompletionRequest {
            var copy = self
            copy.stream = newStream
            return copy
        }
    }
}
