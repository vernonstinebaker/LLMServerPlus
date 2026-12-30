import Foundation
import Jinja
import LLMServerModels
import OrderedCollections

public struct GenerationRequest: Sendable {
    public let modelPath: String
    public let modelName: String
    public let messages: [OpenAIModels.ChatMessage]
    public let generation: GenerationParameters
    public let stopSequences: [String]
    public let tools: [OpenAIModels.ToolDefinition]
    public let toolChoice: ToolChoiceOption?

    public init(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String] = [],
        tools: [OpenAIModels.ToolDefinition] = [],
        toolChoice: ToolChoiceOption? = nil
    ) {
        self.modelPath = modelPath
        self.modelName = modelName
        self.messages = messages
        self.generation = generation
        self.stopSequences = stopSequences
        self.tools = tools
        self.toolChoice = toolChoice
    }

    public func with(
        messages: [OpenAIModels.ChatMessage]? = nil,
        generation: GenerationParameters
    ) -> GenerationRequest {
        GenerationRequest(
            modelPath: modelPath,
            modelName: modelName,
            messages: messages ?? self.messages,
            generation: generation,
            stopSequences: stopSequences,
            tools: tools,
            toolChoice: toolChoice
        )
    }
}

public struct BackendConcurrencySnapshot: Sendable, Equatable {
    public let pendingCount: Int
    public let activeCount: Int

    public init(pendingCount: Int, activeCount: Int) {
        self.pendingCount = pendingCount
        self.activeCount = activeCount
    }
}

public protocol GenerationBackend: Sendable {
    var identifier: GenerationBackendIdentifier { get }

    func generate(
        requestId _: String,
        request: GenerationRequest
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error>

    func unloadAllModels(except name: String?) async -> [String]
    func prefixCacheStats() async -> PrefixCacheStats
    func concurrencySnapshot() async -> BackendConcurrencySnapshot?
}

public extension GenerationBackend {
    var identifier: GenerationBackendIdentifier {
        .mlx
    }

    func unloadAllModels(except _: String?) async -> [String] {
        []
    }

    func prefixCacheStats() async -> PrefixCacheStats {
        PrefixCacheStats()
    }

    func concurrencySnapshot() async -> BackendConcurrencySnapshot? {
        nil
    }
}

public protocol GenerationSessionManaging: Sendable {
    func backendIdentifier() async -> GenerationBackendIdentifier
    func respondWithTools(_ request: GenerationRequest) async throws -> String
    func respondWithToolsAndUsage(_ request: GenerationRequest) async throws -> UsageResult
    func streamEventsWithTools(_ request: GenerationRequest) async throws
        -> AsyncThrowingStream<ModelRuntimeEvent, Error>
    // periphery:ignore
    func streamWithTools(_ request: GenerationRequest) async throws -> AsyncThrowingStream<String, Error>
    func pendingQueueDepth() async -> Int
    func activeSlotCount() async -> Int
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

    func queueStatusSnapshot() async -> QueueStatusSnapshot {
        QueueStatusSnapshot(queueDepth: 0, activeSlots: 0, queueCapacity: 0, slotCapacity: 0)
    }

    func prefixCacheStats() async -> PrefixCacheStats {
        PrefixCacheStats()
    }

    func unloadAllCachedModels() async -> [String] {
        []
    }

    func respondWithToolsAndUsage(_ request: GenerationRequest) async throws -> UsageResult {
        let text = try await respondWithTools(request)
        return UsageResult(text: text, promptTokens: 0, completionTokens: 0)
    }
}

extension OpenAIModels.ToolChoice {
    var runtimeChoice: ToolChoiceOption {
        switch self {
        case .auto: .auto
        case .none: .none
        case .required: .required
        case let .specific(specific): .function(specific.function.name)
        }
    }
}

extension OpenAIModels.ToolDefinition {
    func tokenizerToolSpec() -> [String: any Sendable] {
        toolSpec(parameters: function.parameters?.toJinjaValue())
    }

    func toolSchemaSpec(nullAsOptional: Bool = false) -> [String: any Sendable] {
        toolSpec(parameters: function.parameters?.toSendableValue(nullAsOptional: nullAsOptional))
    }

    private func toolSpec(parameters: (any Sendable)?) -> [String: any Sendable] {
        var functionSpec: [String: any Sendable] = ["name": function.name]
        if let description = function.description {
            functionSpec["description"] = description
        }
        if let parameters {
            functionSpec["parameters"] = parameters
        }
        return ["type": type, "function": functionSpec]
    }
}

extension OpenAIModels.ChatMessage {
    var textContent: String {
        switch content {
        case let .text(text): text
        case let .parts(parts): parts.compactMap(\.text).joined(separator: "\n")
        case .none: ""
        }
    }

    var imageURLs: [String] {
        guard case let .parts(parts) = content else { return [] }
        return parts.compactMap { $0.type == "image_url" ? $0.imageUrl?.url : nil }
    }

    var videoURLs: [String] {
        guard case let .parts(parts) = content else { return [] }
        return parts.compactMap { $0.type == "video_url" ? $0.videoUrl?.url : nil }
    }
}

extension JSONValue {
    func toJinjaValue() -> Jinja.Value {
        switch self {
        case .null: .null
        case let .bool(b): .boolean(b)
        case let .number(n): .double(n)
        case let .string(s): .string(s)
        case let .array(a): .array(a.map { $0.toJinjaValue() })
        case let .object(o):
            .object(o.reduce(into: OrderedDictionary<String, Jinja.Value>()) { dict, pair in
                dict[pair.key] = pair.value.toJinjaValue()
            })
        }
    }

    func toSendableValue(nullAsOptional: Bool = false) -> any Sendable {
        switch self {
        case .null:
            if nullAsOptional {
                return (any Sendable)?.none
            }
            return NSNull()
        case let .bool(b):
            return b
        case let .number(n):
            return Int(exactly: n) ?? n
        case let .string(s):
            return s
        case let .array(a):
            return a.map { $0.toSendableValue(nullAsOptional: nullAsOptional) }
        case let .object(o):
            return o.mapValues { $0.toSendableValue(nullAsOptional: nullAsOptional) }
        }
    }
}
