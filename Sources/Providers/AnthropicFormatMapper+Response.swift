import Foundation
import LLMServerModels

extension AnthropicFormatMapper {
    public static func anthropicResponseToOpenAI(
        _ response: AnthropicModels.MessagesResponse,
        model: String
    ) -> OpenAIModels.ChatCompletionResponse {
        let text = response.content.compactMap { block -> String? in
            if case let .text(tb) = block {
                return tb.text
            }
            return nil
        }.joined(separator: "\n")

        let finishReason: String = switch response.stopReason {
        case "end_turn": "stop"
        case "max_tokens": "length"
        case let .some(r): r
        case .none: "stop"
        }

        return OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-\(UUID().uuidString.prefix(8))",
            created: Int64(Date().timeIntervalSince1970),
            model: model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: OpenAIModels.ChatMessage(role: "assistant", content: .text(text)),
                finishReason: finishReason
            )],
            usage: OpenAIModels.Usage(
                promptTokens: response.usage.inputTokens,
                completionTokens: response.usage.outputTokens,
                totalTokens: response.usage.inputTokens + response.usage.outputTokens
            )
        )
    }

    public static func openAIResponseToAnthropic(
        _ resp: OpenAIModels.ChatCompletionResponse,
        request _: AnthropicModels.MessagesRequest
    ) -> AnthropicModels.MessagesResponse {
        let content = resp.choices.flatMap(contentBlocks(from:))
        return AnthropicModels.MessagesResponse(
            id: "msg_\(UUID().uuidString.prefix(8))",
            content: content,
            model: resp.model,
            stopReason: anthropicStopReason(for: resp.choices.first?.finishReason),
            usage: AnthropicModels.Usage(
                inputTokens: resp.usage?.promptTokens ?? 0,
                outputTokens: resp.usage?.completionTokens ?? 0
            )
        )
    }

    private static func contentBlocks(from choice: OpenAIModels.Choice) -> [AnthropicModels.ContentBlock] {
        var blocks: [AnthropicModels.ContentBlock] = []
        switch choice.message.content {
        case let .text(text) where !text.isEmpty:
            blocks.append(.text(AnthropicModels.ContentBlock.TextBlock(text: text)))
        case let .parts(parts):
            let text = parts.compactMap(\.text).joined(separator: "\n")
            if !text.isEmpty {
                blocks.append(.text(AnthropicModels.ContentBlock.TextBlock(text: text)))
            }
        case .text, .none:
            break
        }
        for toolCall in choice.message.toolCalls ?? [] {
            blocks.append(toolUseBlock(from: toolCall))
        }
        return blocks
    }

    private static func toolUseBlock(from toolCall: OpenAIModels.ToolCall) -> AnthropicModels.ContentBlock {
        let inputJSON: JSONValue = if
            let data = toolCall.function.arguments.data(using: .utf8),
            let parsed = try? JSONCoding.decode(JSONValue.self, from: data)
        {
            parsed
        } else {
            .object([:])
        }
        return .toolUse(AnthropicModels.ContentBlock.ToolUseBlock(
            id: toolCall.id,
            name: toolCall.function.name,
            input: inputJSON
        ))
    }

    private static func anthropicStopReason(for finishReason: String?) -> String? {
        switch finishReason {
        case "stop": "end_turn"
        case "length": "max_tokens"
        case "tool_calls": "tool_use"
        case nil: nil
        case let other?: other
        }
    }
}
