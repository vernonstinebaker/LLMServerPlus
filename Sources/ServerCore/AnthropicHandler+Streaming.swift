import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1
import Providers

extension AnthropicHandler {
    private struct StreamSession {
        let request: OpenAIModels.ChatCompletionRequest
        let model: String
        let priority: RequestPriority
        let bp: BackpressureHeaders
        let corsHeaders: [(String, String)]
        let context: NIOLoopBound<ChannelHandlerContext>
        let eventLoop: EventLoop
    }

    public func handleMessagesStream(
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)],
        forwardedSessionID: String? = nil
    ) async -> StreamUsage {
        await handleMessagesStreamResult(
            body: body, priority: priority, context: context, eventLoop: eventLoop,
            corsHeaders: corsHeaders, forwardedSessionID: forwardedSessionID
        ).usage
    }

    func handleMessagesStreamResult(
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)],
        forwardedSessionID: String? = nil
    ) async -> (usage: StreamUsage, status: HTTPResponseStatus) {
        guard
            let body,
            let request = try? JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: body) else
        {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return (Self.zeroUsage, .ok)
        }

        let openAIRequest = AnthropicFormatMapper.anthropicRequestToOpenAI(request)
            .with(forwardedSessionID: forwardedSessionID)
        let bp = await modelService.backpressureHeaders()
        return await streamMessages(StreamSession(
            request: openAIRequest,
            model: request.model,
            priority: priority,
            bp: bp,
            corsHeaders: corsHeaders,
            context: context,
            eventLoop: eventLoop
        ))
    }

    private func streamMessages(_ session: StreamSession) async -> (usage: StreamUsage, status: HTTPResponseStatus) {
        let service = modelService
        return await withTaskGroup(of: (usage: StreamUsage, status: HTTPResponseStatus).self) { group in
            group.addTask { await Self.openAndDrainAnthropicStream(service: service, session: session) }
            group.addTask {
                try? await ChannelLiveness.awaitDisconnect(context: session.context, eventLoop: session.eventLoop)
                return (StreamUsage(cancelled: true), Self.clientClosedStatus)
            }
            let result = await group.next() ?? (Self.zeroUsage, .ok)
            group.cancelAll()
            return result
        }
    }

    private static func openAndDrainAnthropicStream(
        service: any ModelService,
        session: StreamSession
    ) async -> (usage: StreamUsage, status: HTTPResponseStatus) {
        let stream: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
        do {
            stream = try await service.streamChat(request: session.request, priority: session.priority)
        } catch is CancellationError {
            return (StreamUsage(cancelled: true), Self.clientClosedStatus)
        } catch {
            let mapped = Self.mapError(error, bp: session.bp)
            Self.writeJSONError(
                status: mapped.status,
                payload: mapped.json,
                headers: session.corsHeaders + mapped.headers,
                context: session.context,
                eventLoop: session.eventLoop
            )
            return (Self.zeroUsage, mapped.status)
        }

        guard !Task.isCancelled else { return (StreamUsage(cancelled: true), Self.clientClosedStatus) }
        SSEStream.writeHeaders(
            context: session.context,
            eventLoop: session.eventLoop,
            corsHeaders: session.corsHeaders + session.bp.headers
        )
        let wrotePrologue = Self.writeStreamPrologue(
            model: session.model, context: session.context, eventLoop: session.eventLoop
        )
        guard wrotePrologue else {
            SSEStream.writeDone(context: session.context, eventLoop: session.eventLoop)
            return (Self.zeroUsage, .ok)
        }
        let keepAliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { break }
                SSEStream.writeComment("keep-alive", context: session.context, eventLoop: session.eventLoop)
            }
        }
        defer { keepAliveTask.cancel() }
        return await (Self.drainAnthropicStream(stream, session: session, keepAliveTask: keepAliveTask), .ok)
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

    private static func drainAnthropicStream(
        _ stream: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>,
        session: StreamSession,
        keepAliveTask: Task<Void, Never>
    ) async -> StreamUsage {
        var writer = AnthropicSSEWriter(context: session.context, eventLoop: session.eventLoop)
        do {
            for try await chunk in stream {
                keepAliveTask.cancel()
                if let aborted = writer.consume(chunk) {
                    return aborted
                }
            }
            return writer.finalize()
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
            SSEStream.writeError(errorMessage(error), context: session.context, eventLoop: session.eventLoop)
            SSEStream.writeDone(context: session.context, eventLoop: session.eventLoop)
            return Self.zeroUsage
        }
    }
}

private struct PendingToolCall {
    var id: String
    var name: String
    var arguments: String

    mutating func merge(_ toolCall: OpenAIModels.ToolCall) {
        if id.isEmpty, !toolCall.id.isEmpty { id = toolCall.id }
        if name.isEmpty, !toolCall.function.name.isEmpty { name = toolCall.function.name }
        arguments += toolCall.function.arguments
    }
}

private struct AnthropicSSEWriter {
    let context: NIOLoopBound<ChannelHandlerContext>
    let eventLoop: EventLoop
    var promptTokens: Int?
    var completionTokens: Int?
    var outputTokens = 0
    var textBlockClosed = false
    var pendingFinishReason: String?
    var pendingToolCalls: [PendingToolCall] = []
    var toolCallIndexByPosition: [Int: Int] = [:]
    var toolCallIndexByID: [String: Int] = [:]

    mutating func consume(_ chunk: OpenAIModels.ChatCompletionChunk) -> AnthropicHandler.StreamUsage? {
        if let usage = chunk.usage {
            promptTokens = usage.promptTokens
            completionTokens = usage.completionTokens
        }
        for choice in chunk.choices {
            if let content = choice.delta.content, !content.isEmpty {
                guard writeTextDelta(content) else { return abortedUsage() }
                outputTokens += 1
            }
            if let toolCalls = choice.delta.toolCalls, !toolCalls.isEmpty {
                recordToolCalls(toolCalls)
            }
            if let finishReason = choice.finishReason {
                pendingFinishReason = finishReason
            }
        }
        return nil
    }

    private func existingToolCallIndex(for toolCall: OpenAIModels.ToolCall) -> Int? {
        if let position = toolCall.index { return toolCallIndexByPosition[position] }
        return toolCall.id.isEmpty ? nil : toolCallIndexByID[toolCall.id]
    }

    private mutating func recordToolCalls(_ toolCalls: [OpenAIModels.ToolCall]) {
        for toolCall in toolCalls {
            if let idx = existingToolCallIndex(for: toolCall) {
                pendingToolCalls[idx].merge(toolCall)
                continue
            }
            let idx = pendingToolCalls.count
            pendingToolCalls.append(.init(
                id: toolCall.id,
                name: toolCall.function.name,
                arguments: toolCall.function.arguments
            ))
            if let position = toolCall.index { toolCallIndexByPosition[position] = idx }
            if !toolCall.id.isEmpty { toolCallIndexByID[toolCall.id] = idx }
        }
    }

    mutating func finalize() -> AnthropicHandler.StreamUsage {
        guard closeTextBlockIfNeeded(), writeToolCalls() else { return abortedUsage() }
        let stopReason = resolvedStopReason
        guard writeMessageEnd(stopReason: stopReason) else { return abortedUsage() }
        return completedUsage()
    }

    private var resolvedStopReason: String {
        if pendingFinishReason == "length" { return "max_tokens" }
        if !pendingToolCalls.isEmpty || pendingFinishReason == "tool_calls" { return "tool_use" }
        return "end_turn"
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

    private func writeToolCalls() -> Bool {
        for (idx, toolCall) in pendingToolCalls.enumerated() {
            let blockIndex = idx + 1
            let start = AnthropicModels.StreamEvent.ContentBlockStartEvent(
                type: "content_block_start",
                index: blockIndex,
                contentBlock: .toolUse(AnthropicModels.ContentBlock.ToolUseBlock(
                    id: toolCall.id, name: toolCall.name, input: .object([:])
                ))
            )
            let delta = AnthropicModels.StreamEvent.ContentBlockDeltaEvent(
                type: "content_block_delta",
                index: blockIndex,
                delta: AnthropicModels.StreamEvent.ContentBlockDeltaEvent.Delta(
                    type: "input_json_delta", partialJson: toolCall.arguments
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
            usage: .init(inputTokens: promptTokens ?? 0, outputTokens: completionTokens ?? outputTokens)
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
