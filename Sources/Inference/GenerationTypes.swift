import Foundation
import LLMServerModels

public struct GenerationParameters: Sendable {
    public let temperature: Float?
    public let maxTokens: Int
    public let topPOverride: Float?
    public let repetitionPenalty: Float?
    public let sessionId: String?
    public let cacheHint: String?

    public init(
        temperature: Float?,
        maxTokens: Int,
        topPOverride: Float? = nil,
        repetitionPenalty: Float? = nil,
        sessionId: String? = nil,
        cacheHint: String? = nil
    ) {
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.topPOverride = topPOverride
        self.repetitionPenalty = repetitionPenalty
        self.sessionId = sessionId
        self.cacheHint = cacheHint
    }
}

public enum ToolChoiceOption: Sendable, Equatable {
    case auto
    case none
    case function(String)
}

public struct ServiceToolInvocation: Error, Sendable {
    public let toolName: String
    public let jsonArguments: String
    public let toolCallId: String?

    public init(toolName: String, jsonArguments: String, toolCallId: String? = nil) {
        self.toolName = toolName
        self.jsonArguments = jsonArguments
        self.toolCallId = toolCallId
    }
}

public enum StreamingToolHint: Sendable {
    private static let sentinel: Character = "\u{FFFE}"
    private static let toolPrefix = "\u{FFFE}tool:"
    private static let argsPrefix = "\u{FFFE}args:"

    public static func encode(_ toolName: String) -> String { toolPrefix + toolName }
    public static func encodeArgs(_ fragment: String) -> String { argsPrefix + fragment }
    public static func isSentinel(_ delta: String) -> Bool { delta.first == sentinel }
    public static func decode(_ delta: String) -> String? {
        guard delta.hasPrefix(toolPrefix) else { return nil }
        return String(delta.dropFirst(toolPrefix.count))
    }

    public static func decodeArgs(_ delta: String) -> String? {
        guard delta.hasPrefix(argsPrefix) else { return nil }
        return String(delta.dropFirst(argsPrefix.count))
    }
}

public enum ModelRuntimeEvent: Sendable, Equatable {
    case tokens(String)
    case toolInvocation(name: String, argsJSON: String)
}

public protocol ModelRuntimeServing: Sendable {
    func respondWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> String

    func streamWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> AsyncThrowingStream<String, Error>
}

extension OpenAIModels.ToolChoice {
    var runtimeChoice: ToolChoiceOption {
        switch self {
        case .auto, .required:
            .auto
        case .none:
            .none
        case .specific(let specific):
            .function(specific.function.name)
        }
    }
}

extension OpenAIModels.ToolDefinition {
    func tokenizerToolSpec() -> [String: any Sendable] {
        var functionSpec: [String: any Sendable] = [
            "name": function.name,
        ]

        if let description = function.description {
            functionSpec["description"] = description
        }

        if let parameters = function.parameters {
            functionSpec["parameters"] = parameters
        }

        return [
            "type": type,
            "function": functionSpec,
        ]
    }
}

extension OpenAIModels.ChatMessage {
    var textContent: String {
        switch content {
        case .text(let text):
            return text
        case .parts(let parts):
            return parts.compactMap(\.text).joined(separator: "\n")
        case .none:
            return ""
        }
    }

    var imageURLs: [String] {
        guard case .parts(let parts) = content else { return [] }
        return parts.compactMap { part in
            guard part.type == "image_url" else { return nil }
            return part.imageUrl?.url
        }
    }
}
