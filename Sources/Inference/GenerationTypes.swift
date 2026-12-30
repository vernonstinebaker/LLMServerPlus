import Foundation
import LLMServerModels

public enum GenerationBackendIdentifier: String, Codable, Sendable, Equatable {
    case mlx
    case foundationModels = "foundation_models"
    case coreAI = "core_ai"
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
        case let .dflash(blockSize), let .mtp(blockSize): blockSize
        case let .ddtree(_, blockSize): blockSize
        case let .dflash2(_, blockSize): blockSize
        case .autoregressive: nil
        }
    }
}

public enum ThinkingPreference: Sendable, Equatable {
    case enabled
    case disabled

    public var isEnabled: Bool {
        self == .enabled
    }

    public init(_ enabled: Bool) {
        self = enabled ? .enabled : .disabled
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
    public let thinking: ThinkingPreference?
    public let thinkingBudgetTokens: Int?
    public let reasoningEffort: String?
    public let draftStrategy: DraftStrategy?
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
        thinking: ThinkingPreference? = nil,
        thinkingBudgetTokens: Int? = nil,
        reasoningEffort: String? = nil,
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
        self.thinking = thinking
        self.thinkingBudgetTokens = thinkingBudgetTokens
        self.reasoningEffort = reasoningEffort
        self.draftStrategy = draftStrategy
        self.draftStrategyFromProfile = draftStrategyFromProfile
    }

    public func with(
        sessionId: String?? = nil,
        cacheHint: String?? = nil
    ) -> GenerationParameters {
        GenerationParameters(
            temperature: temperature,
            maxTokens: maxTokens,
            topPOverride: topPOverride,
            topKOverride: topKOverride,
            minPOverride: minPOverride,
            repetitionPenalty: repetitionPenalty,
            presencePenalty: presencePenalty,
            frequencyPenalty: frequencyPenalty,
            sessionId: sessionId ?? self.sessionId,
            cacheHint: cacheHint ?? self.cacheHint,
            clientSessionId: clientSessionId,
            user: user,
            priority: priority,
            draftModelId: draftModelId,
            draftModelPath: draftModelPath,
            numDraftTokens: numDraftTokens,
            topLogprobs: topLogprobs,
            thinking: thinking,
            thinkingBudgetTokens: thinkingBudgetTokens,
            reasoningEffort: reasoningEffort,
            draftStrategy: draftStrategy,
            draftStrategyFromProfile: draftStrategyFromProfile
        )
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
    case required
    case function(String)
}

public struct ServiceToolInvocation: Error, Sendable {
    public let toolName: String
    public let jsonArguments: String
    public let toolCallId: String?
    public let toolInvocations: [ServiceToolInvocation]?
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
    case finish(reason: String)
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
        case let .finish(reason):
            .finish(reason: reason)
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
    public let rejectedToolCalls: Int?
    public let finishReason: String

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
        rejectedToolCalls: Int? = nil,
        finishReason: String = "stop"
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
        self.finishReason = finishReason
    }
}
