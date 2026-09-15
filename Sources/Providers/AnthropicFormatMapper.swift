import Foundation
import LLMServerModels

public enum AnthropicFormatMapper {
    public static func openAIRequestToAnthropic(
        _ request: OpenAIModels.ChatCompletionRequest,
        stream: Bool
    ) throws -> AnthropicModels.MessagesRequest {
        if let logprobs = request.logprobs, logprobs, let topLogprobs = request.topLogprobs, topLogprobs > 0 {
            throw RemoteCapabilityError(
                provider: "anthropic",
                capability: "logprobs",
                reason: "the Messages API has no logprob return option"
            )
        }
        let penalties: [(Double?, String)] = [
            (request.repetitionPenalty, "repetition_penalty"),
            (request.presencePenalty, "presence_penalty"),
            (request.frequencyPenalty, "frequency_penalty")
        ]
        for (value, name) in penalties where value != nil {
            throw RemoteCapabilityError(
                provider: "anthropic",
                capability: name,
                reason: "the Messages API has no penalty controls"
            )
        }

        var system: String?
        var messages: [AnthropicModels.Message] = []

        for msg in request.messages {
            if msg.role == "system" {
                let text: String = switch msg.content {
                case let .text(t): t
                case let .parts(p): p.compactMap(\.text).joined(separator: "\n")
                case .none: ""
                }
                system = (system.map { $0 + "\n" } ?? "") + text
            } else {
                let content: String = switch msg.content {
                case let .text(t): t
                case let .parts(p): p.compactMap(\.text).joined(separator: "\n")
                case .none: ""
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
            topK: request.topK,
            stopSequences: request.stop,
            tools: request.tools.map { tools in
                tools.map { tool in
                    AnthropicModels.ToolDefinition(
                        name: tool.function.name,
                        description: tool.function.description,
                        inputSchema: tool.function.parameters ?? .object([:])
                    )
                }
            },
            toolChoice: request.toolChoice.map(Self.toolChoiceToAnthropic)
        )
    }

    private static func toolChoiceToAnthropic(_ choice: OpenAIModels.ToolChoice) -> AnthropicModels.ToolChoice {
        switch choice {
        case .auto: .auto
        case .none: .none
        case .required: .any
        case let .specific(specific): .specific(.init(name: specific.function.name))
        }
    }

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

    public static func anthropicRequestToOpenAI(_ req: AnthropicModels.MessagesRequest) -> OpenAIModels
        .ChatCompletionRequest
    {
        var messages: [OpenAIModels.ChatMessage] = []

        if let system = req.system {
            let systemText: String = switch system {
            case let .text(t): t
            case let .blocks(b): b.map(\.text).joined(separator: "\n")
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
            case .auto: .auto
            case .any: .required
            case .none: .none
            case let .specific(s):
                .specific(OpenAIModels.ToolChoice.ToolChoiceSpecific(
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
            topK: req.topK,
            stop: req.stopSequences,
            tools: openAITools,
            toolChoice: openAIToolChoice
        )
    }

    // swiftlint:disable:next cyclomatic_complexity
    public static func openAIResponseToAnthropic(
        _ resp: OpenAIModels.ChatCompletionResponse,
        request _: AnthropicModels.MessagesRequest
    ) -> AnthropicModels.MessagesResponse {
        let content: [AnthropicModels.ContentBlock] = resp.choices.flatMap { choice -> [AnthropicModels.ContentBlock] in
            var blocks: [AnthropicModels.ContentBlock] = []

            switch choice.message.content {
            case let .text(t) where !t.isEmpty:
                blocks.append(.text(AnthropicModels.ContentBlock.TextBlock(text: t)))
            case let .parts(parts):
                let text = parts.compactMap(\.text).joined(separator: "\n")
                if !text.isEmpty {
                    blocks.append(.text(AnthropicModels.ContentBlock.TextBlock(text: text)))
                }
            default:
                break
            }

            if let toolCalls = choice.message.toolCalls {
                for tc in toolCalls {
                    let inputJSON: JSONValue = if
                        let data = tc.function.arguments.data(using: .utf8),
                        let parsed = try? JSONCoding.decode(JSONValue.self, from: data)
                    {
                        parsed
                    } else {
                        .object([:])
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
        case let .some(other): other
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
        convertAssistantMessage(msg)
    default:
        convertUserMessage(msg)
    }
}

private func convertAssistantMessage(_ msg: AnthropicModels.Message) -> [OpenAIModels.ChatMessage] {
    var textParts: [String] = []
    var toolCalls: [OpenAIModels.ToolCall] = []
    switch msg.content {
    case let .text(t):
        textParts.append(t)
    case let .blocks(blocks):
        extractAssistantBlocks(blocks, textParts: &textParts, toolCalls: &toolCalls)
    }
    let content: OpenAIModels.MessageContent? = textParts.isEmpty ? nil : .text(textParts.joined(separator: "\n"))
    return [OpenAIModels.ChatMessage(
        role: "assistant",
        content: content,
        toolCalls: toolCalls.isEmpty ? nil : toolCalls
    )]
}

private func extractAssistantBlocks(
    _ blocks: [AnthropicModels.ContentBlock],
    textParts: inout [String],
    toolCalls: inout [OpenAIModels.ToolCall]
) {
    for block in blocks {
        switch block {
        case let .text(tb):
            textParts.append(tb.text)
        case let .toolUse(tu):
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

private func convertUserMessage(_ msg: AnthropicModels.Message) -> [OpenAIModels.ChatMessage] {
    switch msg.content {
    case let .text(t):
        [OpenAIModels.ChatMessage(role: msg.role, content: .text(t))]
    case let .blocks(blocks):
        convertUserBlocks(blocks, role: msg.role)
    }
}

private func convertUserBlocks(
    _ blocks: [AnthropicModels.ContentBlock],
    role: String
) -> [OpenAIModels.ChatMessage] {
    var result: [OpenAIModels.ChatMessage] = []
    var textParts: [String] = []
    for block in blocks {
        switch block {
        case let .toolResult(tr):
            result.append(OpenAIModels.ChatMessage(
                role: "tool",
                content: .text(tr.content ?? ""),
                toolCallId: tr.toolUseId
            ))
        case let .text(tb):
            textParts.append(tb.text)
        case .toolUse, .unknown:
            break
        }
    }
    if !textParts.isEmpty {
        result.append(OpenAIModels.ChatMessage(
            role: role,
            content: .text(textParts.joined(separator: "\n"))
        ))
    }
    return result
}
