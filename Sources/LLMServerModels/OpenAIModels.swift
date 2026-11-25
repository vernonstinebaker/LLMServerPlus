import Foundation

public enum OpenAIModels {
    public struct ChatCompletionRequest: Codable, Sendable {
        public let model: String
        public let messages: [ChatMessage]
        public let sessionId: String?
        public let maxTokens: Int?
        public let temperature: Double?
        public let topP: Double?
        public let topK: Int?
        public let minP: Double?
        public let stream: Bool?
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
        public let user: String?
        /// Inbound `x-opencode-session`, transport metadata forwarded to
        /// remote providers; deliberately absent from `CodingKeys`.
        public let forwardedSessionID: String?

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
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            model = try container.decode(String.self, forKey: .model)
            messages = try container.decode([ChatMessage].self, forKey: .messages)
            sessionId = try container.decodeIfPresent(String.self, forKey: .sessionId)
            maxTokens = try container.decodeIfPresent(Int.self, forKey: .maxTokens)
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
            self.user = user
            self.forwardedSessionID = forwardedSessionID
        }

        /// Lossless copy with a replaced model id. Every accepted control is
        /// forwarded explicitly so a new field cannot be silently dropped.
        public func with(model newModel: String) -> ChatCompletionRequest {
            ChatCompletionRequest(
                model: newModel,
                messages: messages,
                sessionId: sessionId,
                maxTokens: maxTokens,
                temperature: temperature,
                topP: topP,
                topK: topK,
                minP: minP,
                stream: stream,
                stop: stop,
                tools: tools,
                toolChoice: toolChoice,
                responseFormat: responseFormat,
                includeReasoning: includeReasoning,
                repetitionPenalty: repetitionPenalty,
                presencePenalty: presencePenalty,
                frequencyPenalty: frequencyPenalty,
                draftModel: draftModel,
                numDraftTokens: numDraftTokens,
                draftStrategy: draftStrategy,
                drafterPath: drafterPath,
                blockSize: blockSize,
                branchingBudget: branchingBudget,
                logprobs: logprobs,
                topLogprobs: topLogprobs,
                thinkingBudget: thinkingBudget,
                user: user,
                forwardedSessionID: forwardedSessionID
            )
        }

        public func with(forwardedSessionID newSessionID: String?) -> ChatCompletionRequest {
            ChatCompletionRequest(
                model: model,
                messages: messages,
                sessionId: sessionId,
                maxTokens: maxTokens,
                temperature: temperature,
                topP: topP,
                topK: topK,
                minP: minP,
                stream: stream,
                stop: stop,
                tools: tools,
                toolChoice: toolChoice,
                responseFormat: responseFormat,
                includeReasoning: includeReasoning,
                repetitionPenalty: repetitionPenalty,
                presencePenalty: presencePenalty,
                frequencyPenalty: frequencyPenalty,
                draftModel: draftModel,
                numDraftTokens: numDraftTokens,
                draftStrategy: draftStrategy,
                drafterPath: drafterPath,
                blockSize: blockSize,
                branchingBudget: branchingBudget,
                logprobs: logprobs,
                topLogprobs: topLogprobs,
                thinkingBudget: thinkingBudget,
                user: user,
                forwardedSessionID: newSessionID
            )
        }

        /// Lossless copy with a replaced `stream` flag (used for the required
        /// stream change on upstream chat requests).
        public func with(stream newStream: Bool) -> ChatCompletionRequest {
            ChatCompletionRequest(
                model: model,
                messages: messages,
                sessionId: sessionId,
                maxTokens: maxTokens,
                temperature: temperature,
                topP: topP,
                topK: topK,
                minP: minP,
                stream: newStream,
                stop: stop,
                tools: tools,
                toolChoice: toolChoice,
                responseFormat: responseFormat,
                includeReasoning: includeReasoning,
                repetitionPenalty: repetitionPenalty,
                presencePenalty: presencePenalty,
                frequencyPenalty: frequencyPenalty,
                draftModel: draftModel,
                numDraftTokens: numDraftTokens,
                draftStrategy: draftStrategy,
                drafterPath: drafterPath,
                blockSize: blockSize,
                branchingBudget: branchingBudget,
                logprobs: logprobs,
                topLogprobs: topLogprobs,
                thinkingBudget: thinkingBudget,
                user: user,
                forwardedSessionID: forwardedSessionID
            )
        }
    }

    public struct ChatMessage: Codable, Sendable {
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

    public enum MessageContent: Codable, Sendable {
        case text(String)
        case parts([ContentPart])

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .text(text)
            } else {
                let parts = try container.decode([ContentPart].self)
                self = .parts(parts)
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

    public struct ContentPart: Codable, Sendable {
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

    public struct ImageURL: Codable, Sendable {
        public let url: String
        // periphery:ignore
        public init(url: String) {
            self.url = url
        }
    }

    public struct VideoURL: Codable, Sendable {
        public let url: String
        // periphery:ignore
        public init(url: String) {
            self.url = url
        }
    }

    public struct ToolDefinition: Codable, Sendable {
        public let type: String
        public let function: FunctionDef
        public init(type: String = "function", function: FunctionDef) {
            self.type = type
            self.function = function
        }
    }

    public enum EmbeddingInput: Codable, Sendable, Equatable {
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

    public struct EmbeddingRequest: Codable, Sendable, Equatable {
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

    public struct EmbeddingData: Codable, Sendable, Equatable {
        public let object: String
        public let embedding: [Float]
        public let index: Int

        public init(object: String = "embedding", embedding: [Float], index: Int) {
            self.object = object
            self.embedding = embedding
            self.index = index
        }
    }

    public struct EmbeddingResponse: Codable, Sendable {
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

    public struct FunctionDef: Codable, Sendable {
        public let name: String
        public let description: String?
        public let parameters: JSONValue?

        public init(name: String, description: String? = nil, parameters: JSONValue? = nil) {
            self.name = name
            self.description = description
            self.parameters = parameters
        }
    }

    public struct ToolCall: Codable, Sendable {
        public let index: Int?
        public let id: String
        public let type: String
        public let function: FunctionCall

        private enum CodingKeys: String, CodingKey {
            case id, type, function
            case index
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

    public struct FunctionCall: Codable, Sendable {
        public let name: String
        public let arguments: String
        public init(name: String, arguments: String) {
            self.name = name
            self.arguments = arguments
        }
    }

    public enum ToolChoice: Codable, Sendable {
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

    public struct ResponseFormat: Codable, Sendable {
        public let type: String
        public init(type: String) {
            self.type = type
        }
    }

    public struct TopLogprob: Codable, Sendable {
        public let token: String
        public let logprob: Float
        public let bytes: [Int]?

        public init(token: String, logprob: Float, bytes: [Int]? = nil) {
            self.token = token
            self.logprob = logprob
            self.bytes = bytes
        }
    }

    public struct TokenLogprob: Codable, Sendable {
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

    public struct ChoiceLogprobs: Codable, Sendable {
        public let content: [TokenLogprob]?

        public init(content: [TokenLogprob]? = nil) {
            self.content = content
        }
    }

    public struct ChatCompletionResponse: Codable, Sendable {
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

    public struct Choice: Codable, Sendable {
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

    public struct Usage: Codable, Sendable {
        public struct PromptTokensDetails: Codable, Sendable {
            public let cachedTokens: Int

            private enum CodingKeys: String, CodingKey {
                case cachedTokens = "cached_tokens"
            }

            public init(cachedTokens: Int) {
                self.cachedTokens = cachedTokens
            }
        }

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
            try container.encodeIfPresent(promptTokensDetails, forKey: .promptTokensDetails)
        }
    }

    public struct ChatCompletionChunk: Codable, Sendable {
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
    public struct StreamToolCall: Codable, Sendable {
        public let index: Int?
        public let id: String?
        public let type: String?
        public let function: StreamFunction?

        private enum CodingKeys: String, CodingKey {
            case index, id, type, function
        }

        public init(
            index: Int? = nil,
            id: String? = nil,
            type: String? = nil,
            function: StreamFunction? = nil
        ) {
            self.index = index
            self.id = id
            self.type = type
            self.function = function
        }
    }

    public struct StreamFunction: Codable, Sendable {
        public let name: String?
        public let arguments: String?

        private enum CodingKeys: String, CodingKey {
            case name, arguments
        }

        public init(name: String? = nil, arguments: String? = nil) {
            self.name = name
            self.arguments = arguments
        }
    }

    public struct StreamDelta: Codable, Sendable {
        public let role: String?
        public let content: String?
        public let reasoningContent: String?
        public let toolCalls: [StreamToolCall]?

        private enum CodingKeys: String, CodingKey {
            case role, content
            case reasoningContent = "reasoning_content"
            case toolCalls = "tool_calls"
        }

        public init(
            role: String? = nil,
            content: String? = nil,
            reasoningContent: String? = nil,
            toolCalls: [StreamToolCall]? = nil
        ) {
            self.role = role
            self.content = content
            self.reasoningContent = reasoningContent
            self.toolCalls = toolCalls
        }
    }

    public struct StreamChunkChoice: Codable, Sendable {
        public let index: Int?
        public let delta: StreamDelta
        public let finishReason: String?

        private enum CodingKeys: String, CodingKey {
            case index, delta
            case finishReason = "finish_reason"
        }

        public init(index: Int? = nil, delta: StreamDelta, finishReason: String? = nil) {
            self.index = index
            self.delta = delta
            self.finishReason = finishReason
        }
    }

    public struct StreamChunk: Codable, Sendable {
        public let id: String?
        public let created: Int64?
        public let model: String?
        public let choices: [StreamChunkChoice]?
        public let usage: Usage?

        private enum CodingKeys: String, CodingKey {
            case id, created, model, choices, usage
        }

        public init(
            id: String? = nil,
            created: Int64? = nil,
            model: String? = nil,
            choices: [StreamChunkChoice]? = nil,
            usage: Usage? = nil
        ) {
            self.id = id
            self.created = created
            self.model = model
            self.choices = choices
            self.usage = usage
        }
    }

    public struct ChunkChoice: Codable, Sendable {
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

    public struct Delta: Codable, Sendable {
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

    public struct ModelsResponse: Codable, Sendable {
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

    public struct ModelEntry: Codable, Sendable {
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
