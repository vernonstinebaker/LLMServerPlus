import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1
import Providers

public struct AnthropicHandler {
    public struct StreamUsage: Sendable {
        public let promptTokens: Int?
        public let completionTokens: Int?
        /// True when the client went away before the response finished.
        public let cancelled: Bool

        public init(
            promptTokens: Int? = nil,
            completionTokens: Int? = nil,
            cancelled: Bool = false
        ) {
            self.promptTokens = promptTokens
            self.completionTokens = completionTokens
            self.cancelled = cancelled
        }
    }

    private static let zeroUsage = StreamUsage()

    /// 499: the client closed the connection before the response was finished.
    static let clientClosedStatus = ChannelLiveness.clientClosedStatus

    private let modelService: any ModelService

    public init(modelService: any ModelService) {
        self.modelService = modelService
    }

    public func handleMessages(
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>? = nil,
        eventLoop: EventLoop? = nil,
        forwardedSessionID: String? = nil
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
            .with(forwardedSessionID: forwardedSessionID)

        let bp = await modelService.backpressureHeaders()
        let service = modelService

        do {
            let response = try await ChannelLiveness.completeWithLiveness(
                context: context,
                eventLoop: eventLoop
            ) {
                try await service.completeChat(request: openAIRequest, priority: priority)
            }
            let anthropicResponse = AnthropicFormatMapper.openAIResponseToAnthropic(response, request: request)
            return try (.ok, JSONCoding.encodeString(anthropicResponse), bp.headers)
        } catch is CancellationError {
            return (Self.clientClosedStatus, errorJSON("Client closed the request"), bp.headers)
        } catch SchedulerError.queueFull {
            return (
                .tooManyRequests,
                errorJSON("Server queue is full. Retry after \(bp.retryAfterSeconds) seconds."),
                bp.withRetryAfter
            )
        } catch let error as RemoteCapabilityError {
            return (.badRequest, errorJSON(error.localizedDescription), bp.headers)
        } catch let error as SchedulerError where error.admissionStatus != nil {
            return (
                error.admissionStatus ?? .internalServerError,
                errorJSON(error.admissionMessage ?? error.localizedDescription),
                bp.headers
            )
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription), bp.headers)
        }
    }

    public func handleMessagesStream(
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)],
        forwardedSessionID: String? = nil
    ) async -> StreamUsage {
        guard
            let body,
            let request = try? JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: body) else
        {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return Self.zeroUsage
        }

        let openAIRequest = AnthropicFormatMapper.anthropicRequestToOpenAI(request)
            .with(forwardedSessionID: forwardedSessionID)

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
            ), context: context, eventLoop: eventLoop),
            SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStartEvent(
                type: "content_block_start",
                index: 0,
                contentBlock: .text(AnthropicModels.ContentBlock.TextBlock(text: ""))
            ), context: context, eventLoop: eventLoop) else
        {
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return Self.zeroUsage
        }

        let keepAliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { break }
                SSEStream.writeComment("keep-alive", context: context, eventLoop: eventLoop)
            }
        }
        return await streamMessages(
            request: openAIRequest,
            priority: priority,
            bp: bp,
            context: context,
            eventLoop: eventLoop,
            keepAliveTask: keepAliveTask
        )
    }

    private func streamMessages(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority,
        bp: BackpressureHeaders,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        keepAliveTask: Task<Void, Never>
    ) async -> StreamUsage {
        let isChannelActive = ChannelLiveness.liveness(context: context, eventLoop: eventLoop)
        let service = modelService

        return await withTaskGroup(of: StreamUsage.self) { group in
            group.addTask {
                defer { keepAliveTask.cancel() }
                guard
                    let stream = await Self.makeAnthropicStream(
                        service: service,
                        request: request,
                        priority: priority,
                        bp: bp,
                        context: context,
                        eventLoop: eventLoop,
                        keepAliveTask: keepAliveTask
                    ) else { return Self.zeroUsage }
                return await Self.drainAnthropicStream(
                    stream,
                    bp: bp,
                    context: context,
                    eventLoop: eventLoop,
                    keepAliveTask: keepAliveTask
                )
            }
            group.addTask {
                try? await ChannelLiveness.awaitDisconnect(isChannelActive: isChannelActive)
                return StreamUsage(cancelled: true)
            }
            let result = await group.next() ?? Self.zeroUsage
            group.cancelAll()
            return result
        }
    }

    private static func makeAnthropicStream(
        service: any ModelService,
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority,
        bp: BackpressureHeaders,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        keepAliveTask: Task<Void, Never>
    ) async -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>? {
        do {
            return try await service.streamChat(request: request, priority: priority)
        } catch is CancellationError {
            keepAliveTask.cancel()
            return nil
        } catch SchedulerError.queueFull {
            keepAliveTask.cancel()
            SSEStream.writeError(
                "Server queue is full. Retry after \(bp.retryAfterSeconds) seconds.",
                context: context,
                eventLoop: eventLoop
            )
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return nil
        } catch {
            keepAliveTask.cancel()
            SSEStream.writeError(error.localizedDescription, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return nil
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    private static func drainAnthropicStream(
        _ stream: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>,
        bp: BackpressureHeaders,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        keepAliveTask: Task<Void, Never>
    ) async -> StreamUsage {
        defer { keepAliveTask.cancel() }
        var promptTokens: Int?
        var completionTokens: Int?
        var outputTokens = 0
        var textBlockClosed = false

        do {
            for try await chunk in stream {
                keepAliveTask.cancel()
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
                            SSEStream.writeDone(context: context, eventLoop: eventLoop)
                            return StreamUsage(
                                promptTokens: promptTokens,
                                completionTokens: completionTokens ?? outputTokens,
                                cancelled: Task.isCancelled
                            )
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
                                SSEStream.writeDone(context: context, eventLoop: eventLoop)
                                return StreamUsage(
                                    promptTokens: promptTokens,
                                    completionTokens: completionTokens ?? outputTokens,
                                    cancelled: Task.isCancelled
                                )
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
                                SSEStream.writeDone(context: context, eventLoop: eventLoop)
                                return StreamUsage(
                                    promptTokens: promptTokens,
                                    completionTokens: completionTokens ?? outputTokens,
                                    cancelled: Task.isCancelled
                                )
                            }
                        }
                        guard
                            SSEStream.writeChunk(AnthropicModels.StreamEvent.MessageDeltaEvent(
                                type: "message_delta",
                                delta: AnthropicModels.StreamEvent.MessageDeltaEvent.Delta(stopReason: "tool_use"),
                                usage: .init(inputTokens: 0, outputTokens: outputTokens)
                            ), context: context, eventLoop: eventLoop) else
                        {
                            SSEStream.writeDone(context: context, eventLoop: eventLoop)
                            return StreamUsage(
                                promptTokens: promptTokens,
                                completionTokens: completionTokens ?? outputTokens,
                                cancelled: Task.isCancelled
                            )
                        }
                        SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context, eventLoop: eventLoop)
                        SSEStream.writeDone(context: context, eventLoop: eventLoop)
                        return StreamUsage(
                            promptTokens: promptTokens,
                            completionTokens: completionTokens ?? outputTokens
                        )
                    }

                    if choice.finishReason != nil {
                        if !textBlockClosed {
                            guard
                                SSEStream.writeChunk(AnthropicModels.StreamEvent.ContentBlockStopEvent(
                                    type: "content_block_stop", index: 0
                                ), context: context, eventLoop: eventLoop) else
                            {
                                SSEStream.writeDone(context: context, eventLoop: eventLoop)
                                return StreamUsage(
                                    promptTokens: promptTokens,
                                    completionTokens: completionTokens ?? outputTokens,
                                    cancelled: Task.isCancelled
                                )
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
                            SSEStream.writeDone(context: context, eventLoop: eventLoop)
                            return StreamUsage(
                                promptTokens: promptTokens,
                                completionTokens: completionTokens ?? outputTokens,
                                cancelled: Task.isCancelled
                            )
                        }
                        SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context, eventLoop: eventLoop)
                        SSEStream.writeDone(context: context, eventLoop: eventLoop)
                        return StreamUsage(
                            promptTokens: promptTokens,
                            completionTokens: completionTokens ?? outputTokens
                        )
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
                    return StreamUsage(
                        promptTokens: promptTokens,
                        completionTokens: completionTokens ?? outputTokens,
                        cancelled: Task.isCancelled
                    )
                }
            }
            SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
        } catch is CancellationError {
            return StreamUsage(
                promptTokens: promptTokens,
                completionTokens: completionTokens ?? outputTokens,
                cancelled: true
            )
        } catch SchedulerError.queueFull {
            SSEStream.writeError(
                "Server queue is full. Retry after \(bp.retryAfterSeconds) seconds.",
                context: context,
                eventLoop: eventLoop
            )
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return Self.zeroUsage
        } catch {
            SSEStream.writeError(error.localizedDescription, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return Self.zeroUsage
        }
        return StreamUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens ?? outputTokens
        )
    }

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"type":"error","error":{"type":"invalid_request_error","message":"\#(escaped)"}}"#
    }
}
