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

        guard let request = try? JSONDecoder().decode(AnthropicModels.MessagesRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid Anthropic request body"))
        }

        if request.stream == true {
            return (.badRequest, errorJSON("Streaming requests should use Accept: text/event-stream"))
        }

        let openAIRequest = anthropicToOpenAI(request)

        do {
            let response = try await modelService.completeChat(request: openAIRequest)
            let anthropicResponse = openAIToAnthropic(response, request: request)
            let data = try JSONEncoder().encode(anthropicResponse)
            return (.ok, String(data: data, encoding: .utf8) ?? "{}")
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    public func handleMessagesStream(body: Data?, context: ChannelHandlerContext, corsHeaders: [(String, String)]) async {
        guard let body,
              let request = try? JSONDecoder().decode(AnthropicModels.MessagesRequest.self, from: body) else {
            SSEStream.writeHeaders(context: context, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context)
            SSEStream.writeDone(context: context)
            return
        }

        let openAIRequest = anthropicToOpenAI(request)
        SSEStream.writeHeaders(context: context, corsHeaders: corsHeaders)

        let messageId = "msg_\(UUID().uuidString.prefix(8))"

        SSEStream.writeChunk(#"{"type":"message_start","message":{"id":""# + messageId + #"","type":"message","role":"assistant","content":[],"model":""# + SSEStream.jsonEscape(request.model) + #"","usage":{"input_tokens":0,"output_tokens":0}}}"#, context: context)
        SSEStream.writeChunk(#"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#, context: context)

        do {
            let stream = try await modelService.streamChat(request: openAIRequest)
            var outputTokens = 0

            for try await chunk in stream {
                for choice in chunk.choices {
                    if let content = choice.delta.content, !content.isEmpty {
                        let escaped = SSEStream.jsonEscape(content)
                        SSEStream.writeChunk(#"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(escaped)"}}"#, context: context)
                        outputTokens += 1
                    }
                    if choice.finishReason != nil {
                        SSEStream.writeChunk(#"{"type":"content_block_stop","index":0}"#, context: context)
                        SSEStream.writeChunk(#"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":\#(outputTokens)}}"#, context: context)
                        SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context)
                        SSEStream.writeDone(context: context)
                        return
                    }
                }
            }

            SSEStream.writeChunk(#"{"type":"content_block_stop","index":0}"#, context: context)
            SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context)
            SSEStream.writeDone(context: context)
        } catch {
            SSEStream.writeError(error.localizedDescription, context: context)
            SSEStream.writeDone(context: context)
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
