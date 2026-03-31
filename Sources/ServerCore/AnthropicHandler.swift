import Foundation
import LLMServerModels
import NIOCore
import NIOHTTP1

public struct AnthropicHandler {
    private let modelService: any ModelService

    public init(modelService: any ModelService) {
        self.modelService = modelService
    }

    public func handleMessages(body: Data?) async -> (status: HTTPResponseStatus, json: String) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"))
        }

        guard let request = try? JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid Anthropic request body"))
        }

        let openAIRequest = anthropicToOpenAI(request)

        do {
            let response = try await modelService.completeChat(request: openAIRequest)
            let anthropicResponse = openAIToAnthropic(response, request: request)
            return (.ok, try JSONCoding.encodeString(anthropicResponse))
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    public func handleMessagesStream(body: Data?, context: NIOLoopBound<ChannelHandlerContext>, eventLoop: EventLoop, corsHeaders: [(String, String)]) async {
        guard let body,
              let request = try? JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: body) else {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return
        }

        let openAIRequest = anthropicToOpenAI(request)
        SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)

        let messageId = "msg_\(UUID().uuidString.prefix(8))"

        SSEStream.writeChunk(AnthropicModels.StreamEvent.MessageStartEvent(
            type: "message_start",
            message: AnthropicModels.MessagesResponse(
                id: messageId,
                content: [],
                model: request.model,
                usage: .init(inputTokens: 0, outputTokens: 0)
            )
        ), context: context, eventLoop: eventLoop)

        SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStartEvent(
            type: "content_block_start",
            index: 0,
            contentBlock: .text(AnthropicModels.ContentBlock.TextBlock(text: ""))
        ), context: context, eventLoop: eventLoop)

        let keepAliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { break }
                SSEStream.writeComment("keep-alive", context: context, eventLoop: eventLoop)
            }
        }

        do {
            let stream = try await modelService.streamChat(request: openAIRequest)
            keepAliveTask.cancel()
            var outputTokens = 0
            var textBlockClosed = false

            for try await chunk in stream {
                for choice in chunk.choices {
                    if let content = choice.delta.content, !content.isEmpty {
                        SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockDeltaEvent(
                            type: "content_block_delta",
                            index: 0,
                            delta: AnthropicModels.StreamEvent.ContentBlockDeltaEvent.Delta(type: "text_delta", text: content)
                        ), context: context, eventLoop: eventLoop)
                        outputTokens += 1
                    }

                    if let toolCalls = choice.delta.toolCalls, !toolCalls.isEmpty {
                        if !textBlockClosed {
                            SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStopEvent(
                                type: "content_block_stop", index: 0
                            ), context: context, eventLoop: eventLoop)
                            textBlockClosed = true
                        }
                        for (idx, tc) in toolCalls.enumerated() {
                            let blockIndex = idx + 1
                            SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStartEvent(
                                type: "content_block_start",
                                index: blockIndex,
                                contentBlock: .toolUse(AnthropicModels.ContentBlock.ToolUseBlock(
                                    id: tc.id, name: tc.function.name, input: .object([:])))
                            ), context: context, eventLoop: eventLoop)
                            SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockDeltaEvent(
                                type: "content_block_delta",
                                index: blockIndex,
                                delta: AnthropicModels.StreamEvent.ContentBlockDeltaEvent.Delta(
                                    type: "input_json_delta", partialJson: tc.function.arguments)
                            ), context: context, eventLoop: eventLoop)
                            SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStopEvent(
                                type: "content_block_stop", index: blockIndex
                            ), context: context, eventLoop: eventLoop)
                        }
                        SSEStream.writeChunk(AnthropicModels.StreamEvent.MessageDeltaEvent(
                            type: "message_delta",
                            delta: AnthropicModels.StreamEvent.MessageDeltaEvent.Delta(stopReason: "tool_use"),
                            usage: .init(inputTokens: 0, outputTokens: outputTokens)
                        ), context: context, eventLoop: eventLoop)
                        SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context, eventLoop: eventLoop)
                        SSEStream.writeDone(context: context, eventLoop: eventLoop)
                        return
                    }

                    if choice.finishReason != nil {
                        if !textBlockClosed {
                            SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStopEvent(
                                type: "content_block_stop", index: 0
                            ), context: context, eventLoop: eventLoop)
                            textBlockClosed = true
                        }
                        let stopReason = choice.finishReason == "length" ? "max_tokens" : "end_turn"
                        SSEStream.writeChunk(AnthropicModels.StreamEvent.MessageDeltaEvent(
                            type: "message_delta",
                            delta: AnthropicModels.StreamEvent.MessageDeltaEvent.Delta(stopReason: stopReason),
                            usage: .init(inputTokens: 0, outputTokens: outputTokens)
                        ), context: context, eventLoop: eventLoop)
                        SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context, eventLoop: eventLoop)
                        SSEStream.writeDone(context: context, eventLoop: eventLoop)
                        return
                    }
                }
            }

            if !textBlockClosed {
                SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStopEvent(
                    type: "content_block_stop", index: 0
                ), context: context, eventLoop: eventLoop)
            }
            SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
        } catch {
            SSEStream.writeError(error.localizedDescription, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
        }
    }

    // MARK: - Format Conversion

    private func anthropicToOpenAI(_ req: AnthropicModels.MessagesRequest) -> OpenAIModels.ChatCompletionRequest {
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

    private func openAIToAnthropic(_ resp: OpenAIModels.ChatCompletionResponse, request: AnthropicModels.MessagesRequest) -> AnthropicModels.MessagesResponse {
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

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"type":"error","error":{"type":"invalid_request_error","message":"\#(escaped)"}}"#
    }
}
