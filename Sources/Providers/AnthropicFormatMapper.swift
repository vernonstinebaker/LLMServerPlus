import Foundation
import LLMServerModels

public enum AnthropicFormatMapper {

    public static func openAIRequestToAnthropic(_ request: OpenAIModels.ChatCompletionRequest, stream: Bool) -> AnthropicModels.MessagesRequest {
        var system: String? = nil
        var messages: [AnthropicModels.Message] = []

        for msg in request.messages {
            if msg.role == "system" {
                let text: String
                switch msg.content {
                case .text(let t): text = t
                case .parts(let p): text = p.compactMap(\.text).joined(separator: "\n")
                case .none: text = ""
                }
                system = (system.map { $0 + "\n" } ?? "") + text
            } else {
                let content: String
                switch msg.content {
                case .text(let t): content = t
                case .parts(let p): content = p.compactMap(\.text).joined(separator: "\n")
                case .none: content = ""
                }
                messages.append(AnthropicModels.Message(role: msg.role, content: .text(content)))
            }
        }

        return AnthropicModels.MessagesRequest(
            model: request.model,
            maxTokens: request.maxTokens ?? 1024,
            messages: messages,
            system: system.map { .text($0) },
            stream: stream,
            temperature: request.temperature,
            topP: request.topP,
            stopSequences: request.stop
        )
    }

    public static func anthropicResponseToOpenAI(_ response: AnthropicModels.MessagesResponse, model: String) -> OpenAIModels.ChatCompletionResponse {
        let text = response.content.compactMap { block -> String? in
            if case .text(let tb) = block { return tb.text }
            return nil
        }.joined(separator: "\n")

        let finishReason: String = switch response.stopReason {
        case "end_turn": "stop"
        case "max_tokens": "length"
        case .some(let r): r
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

    public static func anthropicRequestToOpenAI(_ req: AnthropicModels.MessagesRequest) -> OpenAIModels.ChatCompletionRequest {
        var messages: [OpenAIModels.ChatMessage] = []

        if let system = req.system {
            let systemText: String
            switch system {
            case .text(let t): systemText = t
            case .blocks(let b): systemText = b.map(\.text).joined(separator: "\n")
            }
            messages.append(OpenAIModels.ChatMessage(role: "system", content: .text(systemText)))
        }

        for msg in req.messages {
            messages.append(contentsOf: convertAnthropicMessage(msg))
        }

        let openAITools = req.tools?.map { tool in
            OpenAIModels.ToolDefinition(
                type: "function",
                function: OpenAIModels.FunctionDef(
                    name: tool.name,
                    description: tool.description,
                    parameters: tool.inputSchema
                )
            )
        }

        let openAIToolChoice = req.toolChoice.map { tc -> OpenAIModels.ToolChoice in
            switch tc {
            case .auto: return .auto
            case .any: return .required
            case .none: return .none
            case .specific(let s):
                return .specific(OpenAIModels.ToolChoice.ToolChoiceSpecific(
                    function: OpenAIModels.ToolChoice.FunctionChoice(name: s.name)
                ))
            }
        }

        return OpenAIModels.ChatCompletionRequest(
            model: req.model,
            messages: messages,
            maxTokens: req.maxTokens,
            temperature: req.temperature,
            topP: req.topP,
            stop: req.stopSequences,
            tools: openAITools,
            toolChoice: openAIToolChoice
        )
    }

    public static func openAIResponseToAnthropic(_ resp: OpenAIModels.ChatCompletionResponse, request: AnthropicModels.MessagesRequest) -> AnthropicModels.MessagesResponse {
        let content: [AnthropicModels.ContentBlock] = resp.choices.flatMap { choice -> [AnthropicModels.ContentBlock] in
            var blocks: [AnthropicModels.ContentBlock] = []

            switch choice.message.content {
            case .text(let t) where !t.isEmpty:
                blocks.append(.text(AnthropicModels.ContentBlock.TextBlock(text: t)))
            case .parts(let parts):
                let text = parts.compactMap(\.text).joined(separator: "\n")
                if !text.isEmpty {
                    blocks.append(.text(AnthropicModels.ContentBlock.TextBlock(text: text)))
                }
            default:
                break
            }

            if let toolCalls = choice.message.toolCalls {
                for tc in toolCalls {
                    let inputJSON: JSONValue
                    if let data = tc.function.arguments.data(using: .utf8),
                       let parsed = try? JSONCoding.decode(JSONValue.self, from: data) {
                        inputJSON = parsed
                    } else {
                        inputJSON = .object([:])
                    }
                    blocks.append(.toolUse(AnthropicModels.ContentBlock.ToolUseBlock(
                        id: tc.id,
                        name: tc.function.name,
                        input: inputJSON
                    )))
                }
            }

            return blocks
        }

        let anthropicStop: String? = switch resp.choices.first?.finishReason {
        case "stop": "end_turn"
        case "length": "max_tokens"
        case "tool_calls": "tool_use"
        case nil: .none
        case .some(let other): other
        }

        return AnthropicModels.MessagesResponse(
            id: "msg_\(UUID().uuidString.prefix(8))",
            content: content,
            model: resp.model,
            stopReason: anthropicStop,
            usage: AnthropicModels.Usage(
                inputTokens: resp.usage?.promptTokens ?? 0,
                outputTokens: resp.usage?.completionTokens ?? 0
            )
        )
    }
}

private func convertAnthropicMessage(_ msg: AnthropicModels.Message) -> [OpenAIModels.ChatMessage] {
    switch msg.role {
    case "assistant":
        var textParts: [String] = []
        var toolCalls: [OpenAIModels.ToolCall] = []
        switch msg.content {
        case .text(let t):
            textParts.append(t)
        case .blocks(let blocks):
            for block in blocks {
                switch block {
                case .text(let tb):
                    textParts.append(tb.text)
                case .toolUse(let tu):
                    let argsString = (try? JSONCoding.encodeString(tu.input)) ?? "{}"
                    toolCalls.append(OpenAIModels.ToolCall(
                        id: tu.id,
                        function: OpenAIModels.FunctionCall(name: tu.name, arguments: argsString)
                    ))
                case .toolResult, .unknown:
                    break
                }
            }
        }
        let content: OpenAIModels.MessageContent? = textParts.isEmpty ? nil : .text(textParts.joined(separator: "\n"))
        return [OpenAIModels.ChatMessage(
            role: "assistant",
            content: content,
            toolCalls: toolCalls.isEmpty ? nil : toolCalls
        )]

    default:
        switch msg.content {
        case .text(let t):
            return [OpenAIModels.ChatMessage(role: msg.role, content: .text(t))]
        case .blocks(let blocks):
            var result: [OpenAIModels.ChatMessage] = []
            var textParts: [String] = []
            for block in blocks {
                switch block {
                case .toolResult(let tr):
                    result.append(OpenAIModels.ChatMessage(
                        role: "tool",
                        content: .text(tr.content ?? ""),
                        toolCallId: tr.toolUseId
                    ))
                case .text(let tb):
                    textParts.append(tb.text)
                case .toolUse, .unknown:
                    break
                }
            }
            if !textParts.isEmpty {
                result.append(OpenAIModels.ChatMessage(role: msg.role, content: .text(textParts.joined(separator: "\n"))))
            }
            return result
        }
    }
}
