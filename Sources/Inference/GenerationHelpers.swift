import CoreImage
import Foundation
import LLMServerModels
import MLX
@preconcurrency import MLXLMCommon
import MLXVLM

private struct ModelConfigHints: Decodable {
    let modelType: String?
    let visionConfig: Bool
    let imageTokenID: Int?
    let videoTokenID: Int?
    let architectures: [String]?

    enum CodingKeys: String, CodingKey {
        case modelType = "model_type"
        case visionConfig = "vision_config"
        case imageTokenID = "image_token_id"
        case videoTokenID = "video_token_id"
        case architectures
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        modelType = try container.decodeIfPresent(String.self, forKey: .modelType)
        visionConfig = container.contains(.visionConfig)
        imageTokenID = try container.decodeIfPresent(Int.self, forKey: .imageTokenID)
        videoTokenID = try container.decodeIfPresent(Int.self, forKey: .videoTokenID)
        architectures = try container.decodeIfPresent([String].self, forKey: .architectures)
    }
}

// Pure utility functions used exclusively by MLXGenerationBackend: model file
// scanning, vision-model detection, prefix-hash computation, tokenizer-tool
// building, and OpenAI → MLX message mapping. None of these functions carry
// actor state or model-lifecycle side-effects.

public func computeWeightsSizeBytes(at url: URL) -> Int64 {
    let fileManager = FileManager.default
    guard
        let contents = try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

    var total: Int64 = 0
    for fileURL in contents where fileURL.pathExtension.lowercased() == "safetensors" {
        let resolved = fileURL.resolvingSymlinksInPath()
        if
            let attributes = try? fileManager.attributesOfItem(atPath: resolved.path),
            let size = attributes[.size] as? NSNumber
        {
            total += size.int64Value
        }
    }
    return total
}

public func isVisionModel(at modelURL: URL) -> Bool {
    let configURL = modelURL.appendingPathComponent("config.json")
    guard
        let data = try? Data(contentsOf: configURL),
        let object = try? JSONDecoder.json5().decode(ModelConfigHints.self, from: data) else
    {
        return false
    }

    // Prism Hadamard packs carry a vision tower but serve text-only through the
    // registered Prism model type; the VLM path would refuse or bypass rotation.
    if object.modelType == "prism_hadamard_qwen35" {
        return false
    }

    // If any vision hint exists in config.json, require a complete preprocessor
    // that actually contains image_mean. This catches partial VLM configs from
    // forks such as unsolth/Qwen3.6 that lack the required image preprocessor keys.
    let hasVisionHint = object.visionConfig
        || object.imageTokenID != nil
        || object.videoTokenID != nil
        || (object.architectures?.contains { arch in
            arch.localizedCaseInsensitiveContains("conditionalgeneration")
                || arch.localizedCaseInsensitiveContains("vision")
                || arch.localizedCaseInsensitiveContains("vlm")
        } ?? false)

    if hasVisionHint {
        let preprocURL = modelURL.appendingPathComponent("preprocessor_config.json")
        let processorURL = modelURL.appendingPathComponent("processor_config.json")
        let preprocObj: [String: Any]? = {
            guard
                let data = try? Data(contentsOf: preprocURL),
                let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return obj
        }()
        let processorObj: [String: Any]? = {
            guard
                let data = try? Data(contentsOf: processorURL),
                let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return obj
        }()
        let hasImageMean =
            preprocObj?["image_mean"] != nil
                || processorObj?["image_mean"] != nil
                || (processorObj?["image_processor"] as? [String: Any])?["image_mean"] != nil
        guard hasImageMean else { return false }
    }

    return hasVisionHint
}

public func cacheLimitForLoad(weightsSizeBytes: Int64, systemMax: Int) -> Int {
    min(Int(weightsSizeBytes), systemMax)
}

public func makeTokenizerTools(
    tools: [OpenAIModels.ToolDefinition],
    toolChoice: ToolChoiceOption?
) -> [[String: any Sendable]]? {
    filteredTools(tools: tools, toolChoice: toolChoice)?.map { $0.tokenizerToolSpec() }
}

public func makeToolValidationSchemas(
    tools: [OpenAIModels.ToolDefinition],
    toolChoice: ToolChoiceOption?
) -> [[String: any Sendable]]? {
    filteredTools(tools: tools, toolChoice: toolChoice)?.map { $0.toolSchemaSpec() }
}

public func makeToolTemplateSchemas(
    tools: [OpenAIModels.ToolDefinition],
    toolChoice: ToolChoiceOption?
) -> [[String: any Sendable]]? {
    filteredTools(tools: tools, toolChoice: toolChoice)?.map { $0.toolSchemaSpec(nullAsOptional: true) }
}

private func filteredTools(
    tools: [OpenAIModels.ToolDefinition],
    toolChoice: ToolChoiceOption?
) -> [OpenAIModels.ToolDefinition]? {
    guard !tools.isEmpty else { return nil }
    let filtered: [OpenAIModels.ToolDefinition]
    switch toolChoice {
    case .some(.none):
        return nil
    case let .some(.function(name)):
        filtered = tools.filter { $0.function.name == name }
    case .some(.auto), .some(.required), nil:
        filtered = tools
    }
    return filtered.isEmpty ? nil : filtered
}

public func applyingToolChoiceDirective(
    to messages: [OpenAIModels.ChatMessage],
    toolChoice: ToolChoiceOption?
) -> [OpenAIModels.ChatMessage] {
    let directive: String
    switch toolChoice {
    case .some(.required):
        directive = "You must call one of the provided tools now. Do not respond with plain text."
    case let .some(.function(name)):
        directive = "You must call the '\(name)' tool now. Do not respond with plain text."
    case .some(.auto), .some(.none), nil:
        return messages
    }
    guard let first = messages.first, first.role == "system" || first.role == "developer" else {
        return [.init(role: "system", content: .text(directive))] + messages
    }
    var updated = messages
    let combined = first.textContent.isEmpty ? directive : "\(first.textContent)\n\n\(directive)"
    updated[0] = .init(role: first.role, content: .text(combined))
    return updated
}

/// The `additionalContext` a generation request's thinking preference and
/// reasoning effort map to, or `nil` when nothing should be injected and the
/// model's chat template keeps its protocol default.
///
/// A protocol that declares no ``ReasoningConfig/budgetTransition`` cannot
/// start from a closed reasoning span: Qwen4 answers a prompt whose generation
/// prompt closes `<think>` with immediate EOS and never produces a token. The
/// fork declares such protocols with `promptStrategy: .templateFlag(defaultOn:
/// true)`, so instead of forcing thinking off, leave the flag unset and let
/// the template default apply. Explicit enable requests are always forwarded;
/// an explicit disable is only forwarded when the protocol can honor it.
/// A non-empty `reasoningEffort` is forwarded verbatim so each template
/// validates its own accepted values (e.g. Qwen4's `"low"`).
public func thinkingTemplateContext(
    thinking: ThinkingPreference?,
    reasoningConfig: ReasoningConfig?,
    reasoningEffort: String? = nil
) -> [String: any Sendable]? {
    var context: [String: any Sendable] = [:]
    if let thinking, thinking != .disabled || reasoningConfig?.budgetTransition != nil {
        context["enable_thinking"] = thinking.isEnabled
    }
    if let reasoningEffort, !reasoningEffort.isEmpty {
        context["reasoning_effort"] = reasoningEffort
    }
    return context.isEmpty ? nil : context
}

public func effectiveStopSequences(
    _ stopSequences: [String],
    tools: [OpenAIModels.ToolDefinition],
    toolCallFormat: ToolCallFormat? = nil
) -> [String] {
    guard !tools.isEmpty else { return stopSequences }
    // With no resolved dialect, keep the legacy Qwen-style default pair.
    let frames = toolCallFormat?.closingStopStrings ?? ["</tool_call>", "</function>"]
    var sequences = stopSequences
    for frame in frames where !sequences.contains(frame) {
        sequences.append(frame)
    }
    return sequences
}

public func mapOpenAIChatToMLX(_ messages: [OpenAIModels.ChatMessage]) -> [MLXLMCommon.Chat.Message] {
    messages.map { message in
        let content = serializedPromptContent(for: message)
        switch message.role {
        case "system", "developer":
            return MLXLMCommon.Chat.Message(
                role: .system,
                content: content,
                images: extractImageSources(from: message),
                videos: extractVideoSources(from: message)
            )
        case "assistant":
            return MLXLMCommon.Chat.Message(
                role: .assistant,
                content: content,
                images: extractImageSources(from: message),
                videos: extractVideoSources(from: message),
                tool: message.toolCalls.map { calls in
                    .calls(calls.map(mlxDerivedToolCall(from:)))
                }
            )
        case "tool":
            return MLXLMCommon.Chat.Message(
                role: .tool,
                content: content,
                images: extractImageSources(from: message),
                videos: extractVideoSources(from: message),
                tool: .result(id: message.toolCallId ?? message.name ?? "", name: message.name)
            )
        default:
            return MLXLMCommon.Chat.Message(
                role: .user,
                content: content,
                images: extractImageSources(from: message),
                videos: extractVideoSources(from: message)
            )
        }
    }
}

private func mlxDerivedToolCall(from call: OpenAIModels.ToolCall) -> MLXLMCommon.ToolCall {
    let arguments: [String: any Sendable] = if
        let data = call.function.arguments.data(using: .utf8),
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: any Sendable]
    {
        object
    } else {
        [:]
    }
    return MLXLMCommon.ToolCall(
        function: .init(name: call.function.name, arguments: arguments),
        id: call.id
    )
}

private func serializedPromptContent(for message: OpenAIModels.ChatMessage) -> String {
    var segments: [String] = []

    if let name = message.name, !name.isEmpty {
        segments.append("<name>\(name)</name>")
    }

    let text = message.textContent
    if !text.isEmpty {
        segments.append(text)
    }

    if let toolCalls = message.toolCalls, !toolCalls.isEmpty {
        let payload = toolCalls.map { call in
            [
                "id": call.id,
                "type": call.type,
                "name": call.function.name,
                "arguments": call.function.arguments
            ]
        }
        if
            let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
            let json = String(data: data, encoding: .utf8)
        {
            segments.append("<tool_calls>\(json)</tool_calls>")
        }
    }

    if let toolCallId = message.toolCallId, !toolCallId.isEmpty {
        segments.append("<tool_call_id>\(toolCallId)</tool_call_id>")
    }

    return segments.joined(separator: "\n")
}

private func extractImageSources(from message: OpenAIModels.ChatMessage) -> [MLXLMCommon.UserInput.Image] {
    guard !message.imageURLs.isEmpty else { return [] }

    var sources: [MLXLMCommon.UserInput.Image] = []
    for urlString in message.imageURLs {
        if
            urlString.hasPrefix("data:image/"),
            let comma = urlString.firstIndex(of: ",")
        {
            let base64String = String(urlString[urlString.index(after: comma)...])
            if
                let imageData = Data(base64Encoded: base64String),
                let image = CIImage(data: imageData)
            {
                sources.append(.ciImage(image))
            }
        } else if let url = URL(string: urlString) {
            sources.append(.url(url))
        }
    }
    return sources
}

private func extractVideoSources(from message: OpenAIModels.ChatMessage) -> [MLXLMCommon.UserInput.Video] {
    guard !message.videoURLs.isEmpty else { return [] }

    var sources: [MLXLMCommon.UserInput.Video] = []
    for urlString in message.videoURLs {
        if let url = URL(string: urlString) {
            sources.append(.url(url))
        }
    }
    return sources
}
