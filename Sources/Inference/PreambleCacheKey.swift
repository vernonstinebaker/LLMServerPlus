import CryptoKit
import Foundation
import LLMServerModels

public struct PreambleCacheKey: Hashable, Sendable {
    public let modelName: String
    public let digest: String

    public init(modelName: String, digest: String) {
        self.modelName = modelName
        self.digest = digest
    }

    public static func make(
        modelName: String,
        instructions: String,
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?,
        additionalContext: [String: any Sendable]?
    ) -> PreambleCacheKey {
        let toolChoiceValue = switch toolChoice {
        case .some(.auto): "auto"
        case .some(.none): "none"
        case .some(.required): "required"
        case let .some(.function(name)): "function:\(name)"
        case nil: "default"
        }
        let toolSpecs: [[String: Any]] = (makeToolTemplateSchemas(tools: tools, toolChoice: toolChoice) ?? [])
            .map { dict in
                dict.mapValues { sanitizeJSONValue($0) }
            }
        let contextObject: [String: Any] = (additionalContext ?? [:])
            .mapValues { sanitizeJSONValue($0) }
        let payload: [String: Any] = [
            "instructions": instructions,
            "tool_choice": toolChoiceValue,
            "tools": toolSpecs,
            "additional_context": contextObject
        ]
        let canonicalData: Data = if
            JSONSerialization.isValidJSONObject(payload),
            let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        {
            data
        } else {
            Data("\(instructions)|\(toolChoiceValue)|\(toolSpecs.count)|\(contextObject.count)".utf8)
        }
        let hash = SHA256.hash(data: canonicalData)
        let digest = hash.map { String(format: "%02x", $0) }.joined()
        return PreambleCacheKey(modelName: modelName, digest: digest)
    }

    public static func splitLeadingSystem(
        _ messages: [OpenAIModels.ChatMessage]
    ) -> (instructions: String?, remaining: [OpenAIModels.ChatMessage]) {
        guard
            messages.count >= 2,
            messages[0].role == "system" || messages[0].role == "developer",
            messages[0].imageURLs.isEmpty,
            messages[0].videoURLs.isEmpty else
        {
            return (nil, messages)
        }
        let instructions = mapOpenAIChatToMLX([messages[0]])[0].content
        return (instructions, Array(messages.dropFirst()))
    }

    public static func isEligible(
        messages: [OpenAIModels.ChatMessage],
        tools: [OpenAIModels.ToolDefinition],
        isQwen4: Bool,
        thinkingBudgetTokens: Int?,
        draftStrategy: DraftStrategy?
    ) -> Bool {
        let hasNonMTPStrategy = switch draftStrategy {
        case nil, .autoregressive, .mtp: false
        case .dflash, .ddtree, .dflash2: true
        }
        return isEligible(
            messages: messages,
            tools: tools,
            isQwen4: isQwen4,
            thinkingBudgetTokens: thinkingBudgetTokens,
            hasDraftStrategy: hasNonMTPStrategy
        )
    }

    public static func isEligible(
        messages: [OpenAIModels.ChatMessage],
        tools: [OpenAIModels.ToolDefinition],
        isQwen4: Bool,
        thinkingBudgetTokens: Int?,
        hasDraftStrategy: Bool
    ) -> Bool {
        guard !hasDraftStrategy else { return false }
        let hasMedia = messages.contains { !$0.imageURLs.isEmpty || !$0.videoURLs.isEmpty }
        guard !hasMedia else { return false }
        let split = splitLeadingSystem(messages)
        guard split.instructions != nil, let lastRole = split.remaining.last?.role else { return false }
        return lastRole == "user" || lastRole == "tool"
    }

    private static func sanitizeJSONValue(_ value: Any) -> Any {
        switch value {
        case let string as String:
            string
        case let number as NSNumber:
            number
        case let dict as [String: Any]:
            dict.mapValues { sanitizeJSONValue($0) }
        case let array as [Any]:
            array.map { sanitizeJSONValue($0) }
        case is NSNull:
            NSNull()
        default:
            String(describing: value)
        }
    }
}
