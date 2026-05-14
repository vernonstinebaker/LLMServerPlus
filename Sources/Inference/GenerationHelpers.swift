import CoreImage
import CryptoKit
import Foundation
import LLMServerModels
import MLX
import MLXLLM
@preconcurrency import MLXLMCommon
import MLXVLM

private struct ModelConfigHints: Decodable {
    let visionConfig: Bool
    let imageTokenID: Int?
    let videoTokenID: Int?
    let architectures: [String]?

    enum CodingKeys: String, CodingKey {
        case visionConfig = "vision_config"
        case imageTokenID = "image_token_id"
        case videoTokenID = "video_token_id"
        case architectures
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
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
        let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
        ) else { return 0 }
    var total: Int64 = 0
    for case let fileURL as URL in enumerator where fileURL.pathExtension.lowercased() == "safetensors" {
        if
            let attributes = try? fileManager.attributesOfItem(atPath: fileURL.path),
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
    if object.visionConfig || object.imageTokenID != nil || object.videoTokenID != nil {
        return true
    }
    if let architectures = object.architectures {
        return architectures.contains { architecture in
            architecture.localizedCaseInsensitiveContains("conditionalgeneration")
                || architecture.localizedCaseInsensitiveContains("vision")
                || architecture.localizedCaseInsensitiveContains("vlm")
        }
    }
    return false
}

public func computePrefixHash(systemContent: String, toolNames: [String], prefixTokens: [Int] = []) -> String {
    let tools = toolNames.sorted().joined(separator: "\0")
    var combined = Data((systemContent + "\0" + tools).utf8)
    if !prefixTokens.isEmpty {
        combined.append(0)
        for token in prefixTokens {
            withUnsafeBytes(of: Int32(truncatingIfNeeded: token).littleEndian) { combined.append(contentsOf: $0) }
        }
    }
    let digest = SHA256.hash(data: combined)
    return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
}

public func cacheLimitForLoad(weightsSizeBytes: Int64, systemMax: Int) -> Int {
    min(Int(weightsSizeBytes), systemMax)
}

public func makeTokenizerTools(
    tools: [OpenAIModels.ToolDefinition],
    toolChoice: ToolChoiceOption?
) -> [[String: any Sendable]]? {
    guard !tools.isEmpty else { return nil }
    let filtered: [OpenAIModels.ToolDefinition]
    switch toolChoice {
    case .some(.none):
        return nil
    case let .some(.function(name)):
        filtered = tools.filter { $0.function.name == name }
    case .some(.auto):
        filtered = tools
    case nil:
        filtered = tools
    }
    guard !filtered.isEmpty else { return nil }
    return filtered.map { $0.tokenizerToolSpec() }
}

public func effectiveStopSequences(_ stopSequences: [String], tools: [OpenAIModels.ToolDefinition]) -> [String] {
    guard !tools.isEmpty else { return stopSequences }
    var sequences = stopSequences
    if !sequences.contains("</tool_call>") { sequences.append("</tool_call>") }
    if !sequences.contains("</function>") { sequences.append("</function>") }
    return sequences
}

public func mapOpenAIChatToMLX(_ messages: [OpenAIModels.ChatMessage]) -> [MLXLMCommon.Chat.Message] {
    messages.map { message in
        let content = serializedPromptContent(for: message)
        switch message.role {
        case "system":
            return MLXLMCommon.Chat.Message(
                role: .system,
                content: content,
                images: extractImageSources(from: message),
                videos: []
            )
        case "assistant":
            return MLXLMCommon.Chat.Message(
                role: .assistant,
                content: content,
                images: extractImageSources(from: message),
                videos: []
            )
        case "tool":
            return MLXLMCommon.Chat.Message(
                role: .tool,
                content: content,
                images: extractImageSources(from: message),
                videos: []
            )
        default:
            return MLXLMCommon.Chat.Message(
                role: .user,
                content: content,
                images: extractImageSources(from: message),
                videos: []
            )
        }
    }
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
