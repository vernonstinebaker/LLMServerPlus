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

        if request.tools != nil || request.toolChoice != nil {
            return (.badRequest, errorJSON("Tool use is not supported"))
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

        if request.tools != nil || request.toolChoice != nil {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Tool use is not supported", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return
        }

        let openAIRequest = anthropicToOpenAI(request)
        SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)

        let messageId = "msg_\(UUID().uuidString.prefix(8))"

        let messageStart = AnthropicModels.StreamEvent.MessageStartEvent(
            type: "message_start",
            message: AnthropicModels.MessagesResponse(
                id: messageId,
                content: [],
                model: request.model,
                usage: .init(inputTokens: 0, outputTokens: 0)
            )
        )
        let contentStart = AnthropicModels.StreamEvent.ContentBlockStartEvent(
            type: "content_block_start",
            index: 0,
            contentBlock: .text(AnthropicModels.ContentBlock.TextBlock(text: ""))
        )

        SSEStream.writeChunk(messageStart, context: context, eventLoop: eventLoop)
        SSEStream.writeChunk(contentStart, context: context, eventLoop: eventLoop)

        do {
            let stream = try await modelService.streamChat(request: openAIRequest)
            var outputTokens = 0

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
                    if choice.finishReason != nil {
                        SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStopEvent(
                            type: "content_block_stop",
                            index: 0
                        ), context: context, eventLoop: eventLoop)
                        SSEStream.writeChunk(AnthropicModels.StreamEvent.MessageDeltaEvent(
                            type: "message_delta",
                            delta: AnthropicModels.StreamEvent.MessageDeltaEvent.Delta(stopReason: "end_turn"),
                            usage: .init(inputTokens: 0, outputTokens: outputTokens)
                        ), context: context, eventLoop: eventLoop)
                        SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context, eventLoop: eventLoop)
                        SSEStream.writeDone(context: context, eventLoop: eventLoop)
                        return
                    }
                }
            }

            SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStopEvent(
                type: "content_block_stop",
                index: 0
            ), context: context, eventLoop: eventLoop)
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
            let content: OpenAIModels.MessageContent
            switch msg.content {
            case .text(let t): content = .text(t)
            case .blocks(let blocks):
                let parts = blocks.compactMap { block -> OpenAIModels.ContentPart? in
                    if case .text(let tb) = block {
                        return OpenAIModels.ContentPart(type: "text", text: tb.text)
                    }
                    return nil
                }
                content = parts.isEmpty ? .text("") : .parts(parts)
            }
            messages.append(OpenAIModels.ChatMessage(role: msg.role, content: content))
        }

        return OpenAIModels.ChatCompletionRequest(
            model: req.model,
            messages: messages,
            maxTokens: req.maxTokens,
            temperature: req.temperature,
            topP: req.topP,
            stop: req.stopSequences
        )
    }

    private func openAIToAnthropic(_ resp: OpenAIModels.ChatCompletionResponse, request: AnthropicModels.MessagesRequest) -> AnthropicModels.MessagesResponse {
        let content: [AnthropicModels.ContentBlock] = resp.choices.compactMap { choice in
            switch choice.message.content {
            case .text(let t):
                return .text(AnthropicModels.ContentBlock.TextBlock(text: t))
            case .parts(let parts):
                let text = parts.compactMap(\.text).joined(separator: "\n")
                return .text(AnthropicModels.ContentBlock.TextBlock(text: text))
            case .none:
                return nil
            }
        }

        let anthropicStop: String? = switch resp.choices.first?.finishReason {
        case "stop": "end_turn"
        case "length": "max_tokens"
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
