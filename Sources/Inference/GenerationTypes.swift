import Foundation
import Jinja
import LLMServerModels
import OrderedCollections

public enum GenerationBackendIdentifier: String, Codable, Sendable, Equatable {
    case mlx
    case foundationModels = "foundation_models"
    case coreAI = "core_ai"
}

public protocol GenerationBackend: Sendable {
    var identifier: GenerationBackendIdentifier { get }

    func generate(
        requestId _: String,
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error>

    func unloadModel(name: String) async
    func unloadAllModels(except name: String?) async -> [String]
    func preloadModel(at path: String, name: String) async throws
    func prefixCacheStats() async -> PrefixCacheStats
    func concurrencySnapshot() async -> BackendConcurrencySnapshot?
}

public struct BackendConcurrencySnapshot: Sendable, Equatable {
    public let pendingCount: Int
    public let activeCount: Int

    public init(pendingCount: Int, activeCount: Int) {
        self.pendingCount = pendingCount
        self.activeCount = activeCount
    }
}

public extension GenerationBackend {
    var identifier: GenerationBackendIdentifier {
        .mlx
    }

    func unloadModel(name _: String) async {}
    func unloadAllModels(except _: String?) async -> [String] {
        []
    }

    func preloadModel(at _: String, name _: String) async throws {}
    func prefixCacheStats() async -> PrefixCacheStats {
        PrefixCacheStats()
    }

    func concurrencySnapshot() async -> BackendConcurrencySnapshot? {
        nil
    }
}

public enum SchedulerError: Error, Sendable {
    case queueFull
    case promptTooLong(tokenCount: Int, limit: Int)
    case queueWaitExceeded(waitMs: Double, limitMs: Double)
    case exceedsResidencyBudget(modelBytes: Int64, budgetBytes: Int64)
}

public enum DraftStrategy: Sendable, Equatable {
    case autoregressive(numDraftTokens: Int)
    case dflash(blockSize: Int)
    case ddtree(branchingBudget: Int, blockSize: Int)
    case dflash2(drafterPath: String, blockSize: Int)
    case mtp(blockSize: Int)

    public var usesBlockDiffusion: Bool {
        switch self {
        case .dflash, .ddtree, .dflash2: true
        case .autoregressive, .mtp: false
        }
    }

    public var usesMTP: Bool {
        switch self {
        case .mtp: true
        case .autoregressive, .dflash, .ddtree, .dflash2: false
        }
    }

    public var kindName: String {
        switch self {
        case .autoregressive: "autoregressive"
        case .dflash: "dflash"
        case .ddtree: "ddtree"
        case .dflash2: "dflash2"
        case .mtp: "mtp"
        }
    }

    public var blockSize: Int? {
        switch self {
        case let .dflash(blockSize), let .mtp(blockSize):
            blockSize
        case let .ddtree(_, blockSize):
            blockSize
        case let .dflash2(_, blockSize):
            blockSize
        case .autoregressive:
            nil
        }
    }
}

public struct GenerationParameters: Sendable {
    public let temperature: Float?
    public let maxTokens: Int
    public let topPOverride: Float?
    public let topKOverride: Int?
    public let minPOverride: Float?
    public let repetitionPenalty: Float?
    public let presencePenalty: Float?
    public let frequencyPenalty: Float?
    public let sessionId: String?
    public let cacheHint: String?
    public let clientSessionId: String?
    public let user: String?
    public let priority: RequestPriority
    public let draftModelId: String?
    public let draftModelPath: String?
    public let numDraftTokens: Int
    public let topLogprobs: Int?
    /// When non-nil, passed to the chat template via `additionalContext["enable_thinking"]`.
    /// `true` → model thinks before responding; `false` → model skips thinking block.
    public let enableThinking: Bool?
    public let thinkingBudgetTokens: Int?
    public let draftStrategy: DraftStrategy?
    /// True when `draftStrategy` was resolved by the configured speculative
    /// profile (e.g. `auto`) rather than requested by the client. Carried
    /// sessions may drop profile-resolved speculation in favor of KV reuse;
    /// client-requested speculation always keeps its explicit path.
    public let draftStrategyFromProfile: Bool

    public init(
        temperature: Float?,
        maxTokens: Int,
        topPOverride: Float? = nil,
        topKOverride: Int? = nil,
        minPOverride: Float? = nil,
        repetitionPenalty: Float? = nil,
        presencePenalty: Float? = nil,
        frequencyPenalty: Float? = nil,
        sessionId: String? = nil,
        cacheHint: String? = nil,
        clientSessionId: String? = nil,
        user: String? = nil,
        priority: RequestPriority = .normal,
        draftModelId: String? = nil,
        draftModelPath: String? = nil,
        numDraftTokens: Int = 2,
        topLogprobs: Int? = nil,
        enableThinking: Bool? = nil,
        thinkingBudgetTokens: Int? = nil,
        draftStrategy: DraftStrategy? = nil,
        draftStrategyFromProfile: Bool = false
    ) {
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.topPOverride = topPOverride
        self.topKOverride = topKOverride
        self.minPOverride = minPOverride
        self.repetitionPenalty = repetitionPenalty
        self.presencePenalty = presencePenalty
        self.frequencyPenalty = frequencyPenalty
        self.sessionId = sessionId
        self.cacheHint = cacheHint
        self.clientSessionId = clientSessionId
        self.user = user
        self.priority = priority
        self.draftModelId = draftModelId
        self.draftModelPath = draftModelPath
        self.numDraftTokens = numDraftTokens
        self.topLogprobs = topLogprobs
        self.enableThinking = enableThinking
        self.thinkingBudgetTokens = thinkingBudgetTokens
        self.draftStrategy = draftStrategy
        self.draftStrategyFromProfile = draftStrategyFromProfile
    }
}

public struct LogprobEntry: Sendable, Equatable {
    public let token: String
    public let logprob: Float

    public init(token: String, logprob: Float) {
        self.token = token
        self.logprob = logprob
    }
}

public struct TokenLogprobData: Sendable, Equatable {
    public let token: String
    public let logprob: Float
    public let topLogprobs: [LogprobEntry]

    public init(token: String, logprob: Float, topLogprobs: [LogprobEntry]) {
        self.token = token
        self.logprob = logprob
        self.topLogprobs = topLogprobs
    }
}

public enum ToolChoiceOption: Sendable, Equatable {
    case auto
    // swiftlint:disable:next discouraged_none_name
    case none
    case function(String)
}

public struct ServiceToolInvocation: Error, Sendable {
    public let toolName: String
    public let jsonArguments: String
    public let toolCallId: String?
    public let toolInvocations: [ServiceToolInvocation]?
    /// Usage accumulated before the tool-call turn, so the structured
    /// tool_calls response can report real token counts.
    public let promptTokens: Int?
    public let completionTokens: Int?
    public let cachedTokens: Int?
    public let queueWaitMs: Double?

    public init(
        toolName: String,
        jsonArguments: String,
        toolCallId: String? = nil,
        toolInvocations: [ServiceToolInvocation]? = nil,
        promptTokens: Int? = nil,
        completionTokens: Int? = nil,
        cachedTokens: Int? = nil,
        queueWaitMs: Double? = nil
    ) {
        self.toolName = toolName
        self.jsonArguments = jsonArguments
        self.toolCallId = toolCallId
        self.toolInvocations = toolInvocations
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.cachedTokens = cachedTokens
        self.queueWaitMs = queueWaitMs
    }
}

public enum StreamingToolHint: Sendable {
    // periphery:ignore
    private static let sentinel: Character = "\u{FFFE}"
    private static let toolPrefix = "\u{FFFE}tool:"
    private static let argsPrefix = "\u{FFFE}args:"

    public static func encode(_ toolName: String) -> String {
        toolPrefix + toolName
    }

    public static func encodeArgs(_ fragment: String) -> String {
        argsPrefix + fragment
    }
}

public enum ModelRuntimeEvent: Sendable, Equatable {
    case scheduling(queueWaitMs: Double)
    case tokens(String)
    case reasoning(String)
    case toolInvocation(name: String, argsJSON: String)
    case rejectedToolCall(reason: String, toolName: String?)
    case usage(promptTokens: Int, completionTokens: Int, cachedTokens: Int = 0, loopDetected: Bool = false)
    case tokenLogprobs(TokenLogprobData)
    case generationStats(GenerationRuntimeStats)

    public var normalized: NormalizedStreamEvent? {
        switch self {
        case .scheduling:
            nil
        case let .tokens(text):
            text.isEmpty ? nil : .content(text)
        case let .reasoning(text):
            .reasoning(text)
        case let .toolInvocation(name, argsJSON):
            .toolInvocation(name: name, argsJSON: argsJSON)
        case let .rejectedToolCall(reason, toolName):
            .rejectedToolCall(reason: reason, toolName: toolName)
        case let .usage(p, c, cached, loopDetected):
            .usage(promptTokens: p, completionTokens: c, cachedTokens: cached, loopDetected: loopDetected)
        case .tokenLogprobs, .generationStats:
            nil
        }
    }
}

public struct UsageResult: Sendable {
    public let text: String
    public let reasoningText: String
    public let promptTokens: Int
    public let completionTokens: Int
    public let cachedTokens: Int
    public let loopDetected: Bool
    public let logprobs: [TokenLogprobData]
    public let queueWaitMs: Double?
    public let generationStats: GenerationRuntimeStats?
    /// Tool-call-shaped emissions the runtime refused to execute.
    public let rejectedToolCalls: Int?

    public init(
        text: String,
        reasoningText: String = "",
        promptTokens: Int,
        completionTokens: Int,
        cachedTokens: Int = 0,
        loopDetected: Bool = false,
        logprobs: [TokenLogprobData] = [],
        queueWaitMs: Double? = nil,
        generationStats: GenerationRuntimeStats? = nil,
        rejectedToolCalls: Int? = nil
    ) {
        self.text = text
        self.reasoningText = reasoningText
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.cachedTokens = cachedTokens
        self.loopDetected = loopDetected
        self.logprobs = logprobs
        self.queueWaitMs = queueWaitMs
        self.generationStats = generationStats
        self.rejectedToolCalls = rejectedToolCalls
    }
}

public protocol GenerationSessionManaging: Sendable {
    func backendIdentifier() async -> GenerationBackendIdentifier

    func respondWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> String

    func respondWithToolsAndUsage(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> UsageResult

    func streamEventsWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error>

    // periphery:ignore
    func streamWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> AsyncThrowingStream<String, Error>

    func pendingQueueDepth() async -> Int
    func activeSlotCount() async -> Int
    func queueCapacity() async -> Int
    func slotCapacity() async -> Int
    func queueStatusSnapshot() async -> QueueStatusSnapshot
    func prefixCacheStats() async -> PrefixCacheStats
    func unloadAllCachedModels() async -> [String]
}

public extension GenerationSessionManaging {
    func backendIdentifier() async -> GenerationBackendIdentifier {
        .mlx
    }

    func pendingQueueDepth() async -> Int {
        0
    }

    func activeSlotCount() async -> Int {
        0
    }

    func queueCapacity() async -> Int {
        0
    }

    func slotCapacity() async -> Int {
        0
    }

    func queueStatusSnapshot() async -> QueueStatusSnapshot {
        QueueStatusSnapshot(queueDepth: 0, activeSlots: 0, queueCapacity: 0, slotCapacity: 0)
    }

    func prefixCacheStats() async -> PrefixCacheStats {
        PrefixCacheStats()
    }

    func unloadAllCachedModels() async -> [String] {
        []
    }

    func respondWithToolsAndUsage(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> UsageResult {
        let text = try await respondWithTools(
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            generation: generation,
            stopSequences: stopSequences,
            tools: tools,
            toolChoice: toolChoice
        )
        return UsageResult(text: text, promptTokens: 0, completionTokens: 0)
    }
}

extension OpenAIModels.ToolChoice {
    var runtimeChoice: ToolChoiceOption {
        switch self {
        case .auto, .required:
            .auto
        case .none:
            .none
        case let .specific(specific):
            .function(specific.function.name)
        }
    }
}

extension OpenAIModels.ToolDefinition {
    func tokenizerToolSpec() -> [String: any Sendable] {
        var functionSpec: [String: any Sendable] = [
            "name": function.name
        ]

        if let description = function.description {
            functionSpec["description"] = description
        }

        if let parameters = function.parameters {
            functionSpec["parameters"] = parameters.toJinjaValue()
        }

        return [
            "type": type,
            "function": functionSpec
        ]
    }
}

extension OpenAIModels.ChatMessage {
    var textContent: String {
        switch content {
        case let .text(text):
            text
        case let .parts(parts):
            parts.compactMap(\.text).joined(separator: "\n")
        case .none:
            ""
        }
    }

    var imageURLs: [String] {
        guard case let .parts(parts) = content else { return [] }
        return parts.compactMap { part in
            guard part.type == "image_url" else { return nil }
            return part.imageUrl?.url
        }
    }

    var videoURLs: [String] {
        guard case let .parts(parts) = content else { return [] }
        return parts.compactMap { part in
            guard part.type == "video_url" else { return nil }
            return part.videoUrl?.url
        }
    }
}

extension JSONValue {
    func toJinjaValue() -> Jinja.Value {
        switch self {
        case .null:
            return .null
        case let .bool(b):
            return .boolean(b)
        case let .number(n):
            return .double(n)
        case let .string(s):
            return .string(s)
        case let .array(a):
            return .array(a.map { $0.toJinjaValue() })
        case let .object(o):
            var dict = OrderedDictionary<String, Jinja.Value>()
            for (k, v) in o {
                dict[k] = v.toJinjaValue()
            }
            return .object(dict)
        }
    }
}
