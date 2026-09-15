import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1
import Providers

public struct AnthropicHandler {
    private let modelService: any ModelService

    public init(modelService: any ModelService) {
        self.modelService = modelService
    }

    public func handleMessages(
        body: Data?,
        priority: RequestPriority = .normal
    ) async -> (
        status: HTTPResponseStatus,
        json: String,
        headers: [(String, String)]
    ) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"), [])
        }

        guard let request = try? JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid Anthropic request body"), [])
        }

        let openAIRequest = AnthropicFormatMapper.anthropicRequestToOpenAI(request)

        let bp = await modelService.backpressureHeaders()

        do {
            let response = try await modelService.completeChat(request: openAIRequest, priority: priority)
            let anthropicResponse = AnthropicFormatMapper.openAIResponseToAnthropic(response, request: request)
            return try (.ok, JSONCoding.encodeString(anthropicResponse), bp.headers)
        } catch SchedulerError.queueFull {
            return (
                .tooManyRequests,
                errorJSON("Server queue is full. Retry after \(bp.retryAfterSeconds) seconds."),
                bp.withRetryAfter
            )
        } catch let error as RemoteCapabilityError {
            return (.badRequest, errorJSON(error.localizedDescription), bp.headers)
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription), bp.headers)
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    public func handleMessagesStream(
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)]
    ) async -> (promptTokens: Int?, completionTokens: Int?) {
        guard
            let body,
            let request = try? JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: body) else
        {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return (nil, nil)
        }

        let openAIRequest = AnthropicFormatMapper.anthropicRequestToOpenAI(request)

        let bp = await modelService.backpressureHeaders()
        SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders + bp.headers)

        let messageId = "msg_\(UUID().uuidString.prefix(8))"

        guard
            SSEStream.writeChunk(AnthropicModels.StreamEvent.MessageStartEvent(
                type: "message_start",
                message: AnthropicModels.MessagesResponse(
                    id: messageId,
                    content: [],
                    model: request.model,
                    usage: .init(inputTokens: 0, outputTokens: 0)
                )
            ), context: context, eventLoop: eventLoop) else
        {
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return (nil, nil)
        }

        guard
            SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStartEvent(
                type: "content_block_start",
                index: 0,
                contentBlock: .text(AnthropicModels.ContentBlock.TextBlock(text: ""))
            ), context: context, eventLoop: eventLoop) else
        {
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return (nil, nil)
        }

        let keepAliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { break }
                SSEStream.writeComment("keep-alive", context: context, eventLoop: eventLoop)
            }
        }

        do {
            let stream = try await modelService.streamChat(request: openAIRequest, priority: priority)
            keepAliveTask.cancel()
            var promptTokens: Int?
            var completionTokens: Int?
            var outputTokens = 0
            var textBlockClosed = false

            for try await chunk in stream {
                if let usage = chunk.usage {
                    promptTokens = usage.promptTokens
                    completionTokens = usage.completionTokens
                }

                for choice in chunk.choices {
                    if let content = choice.delta.content, !content.isEmpty {
                        guard
                            SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockDeltaEvent(
                                type: "content_block_delta",
                                index: 0,
                                delta: AnthropicModels.StreamEvent.ContentBlockDeltaEvent.Delta(
                                    type: "text_delta",
                                    text: content
                                )
                            ), context: context, eventLoop: eventLoop) else
                        {
                            keepAliveTask.cancel()
                            SSEStream.writeDone(context: context, eventLoop: eventLoop)
                            return (promptTokens, completionTokens ?? outputTokens)
                        }
                        outputTokens += 1
                    }

                    if let toolCalls = choice.delta.toolCalls, !toolCalls.isEmpty {
                        if !textBlockClosed {
                            guard
                                SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStopEvent(
                                    type: "content_block_stop", index: 0
                                ), context: context, eventLoop: eventLoop) else
                            {
                                keepAliveTask.cancel()
                                SSEStream.writeDone(context: context, eventLoop: eventLoop)
                                return (promptTokens, completionTokens ?? outputTokens)
                            }
                            textBlockClosed = true
                        }
                        for (idx, tc) in toolCalls.enumerated() {
                            let blockIndex = idx + 1
                            guard
                                SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStartEvent(
                                    type: "content_block_start",
                                    index: blockIndex,
                                    contentBlock: .toolUse(AnthropicModels.ContentBlock.ToolUseBlock(
                                        id: tc.id, name: tc.function.name, input: .object([:])
                                    ))
                                ), context: context, eventLoop: eventLoop),
                                SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockDeltaEvent(
                                    type: "content_block_delta",
                                    index: blockIndex,
                                    delta: AnthropicModels.StreamEvent.ContentBlockDeltaEvent.Delta(
                                        type: "input_json_delta", partialJson: tc.function.arguments
                                    )
                                ), context: context, eventLoop: eventLoop),
                                SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStopEvent(
                                    type: "content_block_stop", index: blockIndex
                                ), context: context, eventLoop: eventLoop) else
                            {
                                keepAliveTask.cancel()
                                SSEStream.writeDone(context: context, eventLoop: eventLoop)
                                return (promptTokens, completionTokens ?? outputTokens)
                            }
                        }
                        guard
                            SSEStream.writeChunk(AnthropicModels.StreamEvent.MessageDeltaEvent(
                                type: "message_delta",
                                delta: AnthropicModels.StreamEvent.MessageDeltaEvent.Delta(stopReason: "tool_use"),
                                usage: .init(inputTokens: 0, outputTokens: outputTokens)
                            ), context: context, eventLoop: eventLoop) else
                        {
                            keepAliveTask.cancel()
                            SSEStream.writeDone(context: context, eventLoop: eventLoop)
                            return (promptTokens, completionTokens ?? outputTokens)
                        }
                        SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context, eventLoop: eventLoop)
                        SSEStream.writeDone(context: context, eventLoop: eventLoop)
                        return (promptTokens, completionTokens ?? outputTokens)
                    }

                    if choice.finishReason != nil {
                        if !textBlockClosed {
                            guard
                                SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStopEvent(
                                    type: "content_block_stop", index: 0
                                ), context: context, eventLoop: eventLoop) else
                            {
                                keepAliveTask.cancel()
                                SSEStream.writeDone(context: context, eventLoop: eventLoop)
                                return (promptTokens, completionTokens ?? outputTokens)
                            }
                            textBlockClosed = true
                        }
                        let stopReason = choice.finishReason == "length" ? "max_tokens" : "end_turn"
                        guard
                            SSEStream.writeChunk(AnthropicModels.StreamEvent.MessageDeltaEvent(
                                type: "message_delta",
                                delta: AnthropicModels.StreamEvent.MessageDeltaEvent.Delta(stopReason: stopReason),
                                usage: .init(inputTokens: 0, outputTokens: outputTokens)
                            ), context: context, eventLoop: eventLoop) else
                        {
                            keepAliveTask.cancel()
                            SSEStream.writeDone(context: context, eventLoop: eventLoop)
                            return (promptTokens, completionTokens ?? outputTokens)
                        }
                        SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context, eventLoop: eventLoop)
                        SSEStream.writeDone(context: context, eventLoop: eventLoop)
                        return (promptTokens, completionTokens ?? outputTokens)
                    }
                }
            }

            if !textBlockClosed {
                guard
                    SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStopEvent(
                        type: "content_block_stop", index: 0
                    ), context: context, eventLoop: eventLoop) else
                {
                    SSEStream.writeDone(context: context, eventLoop: eventLoop)
                    return (promptTokens, completionTokens ?? outputTokens)
                }
            }
            SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return (promptTokens, completionTokens ?? outputTokens)
        } catch SchedulerError.queueFull {
            keepAliveTask.cancel()
            SSEStream.writeError(
                "Server queue is full. Retry after \(bp.retryAfterSeconds) seconds.",
                context: context,
                eventLoop: eventLoop
            )
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return (nil, nil)
        } catch {
            SSEStream.writeError(error.localizedDescription, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return (nil, nil)
        }
    }

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"type":"error","error":{"type":"invalid_request_error","message":"\#(escaped)"}}"#
    }
}
