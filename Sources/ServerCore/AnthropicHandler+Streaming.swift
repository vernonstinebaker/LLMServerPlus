import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1
import Providers

extension AnthropicHandler {
    private struct StreamSession {
        let request: OpenAIModels.ChatCompletionRequest
        let priority: RequestPriority
        let bp: BackpressureHeaders
        let context: NIOLoopBound<ChannelHandlerContext>
        let eventLoop: EventLoop
        let keepAliveTask: Task<Void, Never>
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

        guard Self.writeStreamPrologue(model: request.model, context: context, eventLoop: eventLoop) else {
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
        return await streamMessages(StreamSession(
            request: openAIRequest,
            priority: priority,
            bp: bp,
            context: context,
            eventLoop: eventLoop,
            keepAliveTask: keepAliveTask
        ))
    }

    private static func writeStreamPrologue(
        model: String,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop
    ) -> Bool {
        let messageId = "msg_\(UUID().uuidString.prefix(8))"
        let startEvent = AnthropicModels.StreamEvent.MessageStartEvent(
            type: "message_start",
            message: AnthropicModels.MessagesResponse(
                id: messageId,
                content: [],
                model: model,
                usage: .init(inputTokens: 0, outputTokens: 0)
            )
        )
        let blockStart = AnthropicModels.StreamEvent.ContentBlockStartEvent(
            type: "content_block_start",
            index: 0,
            contentBlock: .text(AnthropicModels.ContentBlock.TextBlock(text: ""))
        )
        return SSEStream.writeChunk(startEvent, context: context, eventLoop: eventLoop)
            && SSEStream.writeChunk(blockStart, context: context, eventLoop: eventLoop)
    }

    private func streamMessages(_ session: StreamSession) async -> StreamUsage {
        let isChannelActive = ChannelLiveness.liveness(context: session.context, eventLoop: session.eventLoop)
        let service = modelService

        return await withTaskGroup(of: StreamUsage.self) { group in
            group.addTask {
                defer { session.keepAliveTask.cancel() }
                guard let stream = await Self.makeAnthropicStream(service: service, session: session) else {
                    return Self.zeroUsage
                }
                return await Self.drainAnthropicStream(stream, session: session)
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
        session: StreamSession
    ) async -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>? {
        do {
            return try await service.streamChat(request: session.request, priority: session.priority)
        } catch is CancellationError {
            session.keepAliveTask.cancel()
            return nil
        } catch SchedulerError.queueFull {
            session.keepAliveTask.cancel()
            SSEStream.writeError(
                "Server queue is full. Retry after \(session.bp.retryAfterSeconds) seconds.",
                context: session.context,
                eventLoop: session.eventLoop
            )
            SSEStream.writeDone(context: session.context, eventLoop: session.eventLoop)
            return nil
        } catch {
            session.keepAliveTask.cancel()
            SSEStream.writeError(error.localizedDescription, context: session.context, eventLoop: session.eventLoop)
            SSEStream.writeDone(context: session.context, eventLoop: session.eventLoop)
            return nil
        }
    }

    private static func drainAnthropicStream(
        _ stream: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>,
        session: StreamSession
    ) async -> StreamUsage {
        defer { session.keepAliveTask.cancel() }
        var writer = AnthropicSSEWriter(context: session.context, eventLoop: session.eventLoop)

        do {
            for try await chunk in stream {
                session.keepAliveTask.cancel()
                if let outcome = writer.consume(chunk) {
                    return outcome
                }
            }
            return writer.finishUnclosedStream()
        } catch is CancellationError {
            return writer.cancelledUsage()
        } catch SchedulerError.queueFull {
            SSEStream.writeError(
                "Server queue is full. Retry after \(session.bp.retryAfterSeconds) seconds.",
                context: session.context,
                eventLoop: session.eventLoop
            )
            SSEStream.writeDone(context: session.context, eventLoop: session.eventLoop)
            return Self.zeroUsage
        } catch {
            SSEStream.writeError(error.localizedDescription, context: session.context, eventLoop: session.eventLoop)
            SSEStream.writeDone(context: session.context, eventLoop: session.eventLoop)
            return Self.zeroUsage
        }
    }
}

private struct AnthropicSSEWriter {
    let context: NIOLoopBound<ChannelHandlerContext>
    let eventLoop: EventLoop
    var promptTokens: Int?
    var completionTokens: Int?
    var outputTokens = 0
    var textBlockClosed = false

    mutating func consume(_ chunk: OpenAIModels.ChatCompletionChunk) -> AnthropicHandler.StreamUsage? {
        if let usage = chunk.usage {
            promptTokens = usage.promptTokens
            completionTokens = usage.completionTokens
        }
        for choice in chunk.choices {
            if let outcome = consumeChoice(choice) {
                return outcome
            }
        }
        return nil
    }

    private mutating func consumeChoice(_ choice: OpenAIModels.ChunkChoice) -> AnthropicHandler.StreamUsage? {
        if let content = choice.delta.content, !content.isEmpty {
            guard writeTextDelta(content) else { return abortedUsage() }
            outputTokens += 1
        }
        if let toolCalls = choice.delta.toolCalls, !toolCalls.isEmpty {
            guard closeTextBlockIfNeeded(), writeToolCalls(toolCalls), writeMessageEnd(stopReason: "tool_use") else {
                return abortedUsage()
            }
            return completedUsage()
        }
        if let finishReason = choice.finishReason {
            let stopReason = finishReason == "length" ? "max_tokens" : "end_turn"
            guard closeTextBlockIfNeeded(), writeMessageEnd(stopReason: stopReason) else {
                return abortedUsage()
            }
            return completedUsage()
        }
        return nil
    }

    mutating func finishUnclosedStream() -> AnthropicHandler.StreamUsage {
        guard closeTextBlockIfNeeded() else { return abortedUsage() }
        SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context, eventLoop: eventLoop)
        SSEStream.writeDone(context: context, eventLoop: eventLoop)
        return completedUsage()
    }

    func cancelledUsage() -> AnthropicHandler.StreamUsage {
        AnthropicHandler.StreamUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens ?? outputTokens,
            cancelled: true
        )
    }

    private func writeTextDelta(_ text: String) -> Bool {
        let event = AnthropicModels.StreamEvent.ContentBlockDeltaEvent(
            type: "content_block_delta",
            index: 0,
            delta: AnthropicModels.StreamEvent.ContentBlockDeltaEvent.Delta(type: "text_delta", text: text)
        )
        return SSEStream.writeChunk(event, context: context, eventLoop: eventLoop)
    }

    private mutating func closeTextBlockIfNeeded() -> Bool {
        guard !textBlockClosed else { return true }
        let stop = AnthropicModels.StreamEvent.ContentBlockStopEvent(type: "content_block_stop", index: 0)
        guard SSEStream.writeChunk(stop, context: context, eventLoop: eventLoop) else { return false }
        textBlockClosed = true
        return true
    }

    private func writeToolCalls(_ toolCalls: [OpenAIModels.ToolCall]) -> Bool {
        for (idx, tc) in toolCalls.enumerated() {
            let blockIndex = idx + 1
            let start = AnthropicModels.StreamEvent.ContentBlockStartEvent(
                type: "content_block_start",
                index: blockIndex,
                contentBlock: .toolUse(AnthropicModels.ContentBlock.ToolUseBlock(
                    id: tc.id, name: tc.function.name, input: .object([:])
                ))
            )
            let delta = AnthropicModels.StreamEvent.ContentBlockDeltaEvent(
                type: "content_block_delta",
                index: blockIndex,
                delta: AnthropicModels.StreamEvent.ContentBlockDeltaEvent.Delta(
                    type: "input_json_delta", partialJson: tc.function.arguments
                )
            )
            let stop = AnthropicModels.StreamEvent.ContentBlockStopEvent(type: "content_block_stop", index: blockIndex)
            guard
                SSEStream.writeChunk(start, context: context, eventLoop: eventLoop),
                SSEStream.writeChunk(delta, context: context, eventLoop: eventLoop),
                SSEStream.writeChunk(stop, context: context, eventLoop: eventLoop) else { return false }
        }
        return true
    }

    private func writeMessageEnd(stopReason: String) -> Bool {
        let delta = AnthropicModels.StreamEvent.MessageDeltaEvent(
            type: "message_delta",
            delta: AnthropicModels.StreamEvent.MessageDeltaEvent.Delta(stopReason: stopReason),
            usage: .init(inputTokens: 0, outputTokens: outputTokens)
        )
        guard SSEStream.writeChunk(delta, context: context, eventLoop: eventLoop) else { return false }
        SSEStream.writeChunk(#"{"type":"message_stop"}"#, context: context, eventLoop: eventLoop)
        SSEStream.writeDone(context: context, eventLoop: eventLoop)
        return true
    }

    private func abortedUsage() -> AnthropicHandler.StreamUsage {
        SSEStream.writeDone(context: context, eventLoop: eventLoop)
        return AnthropicHandler.StreamUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens ?? outputTokens,
            cancelled: Task.isCancelled
        )
    }

    private func completedUsage() -> AnthropicHandler.StreamUsage {
        AnthropicHandler.StreamUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens ?? outputTokens
        )
    }
}
