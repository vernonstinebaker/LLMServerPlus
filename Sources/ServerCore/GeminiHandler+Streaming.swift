import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1
import Providers

extension GeminiHandler {
    private struct StreamSession {
        let request: OpenAIModels.ChatCompletionRequest
        let priority: RequestPriority
        let bp: BackpressureHeaders
        let corsHeaders: [(String, String)]
        let context: NIOLoopBound<ChannelHandlerContext>
        let eventLoop: EventLoop
    }

    public func handleStreamGenerateContent(
        model: String,
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)],
        forwardedSessionID: String? = nil
    ) async -> StreamUsage {
        await handleStreamGenerateContentResult(
            model: model,
            body: body,
            priority: priority,
            context: context,
            eventLoop: eventLoop,
            corsHeaders: corsHeaders,
            forwardedSessionID: forwardedSessionID
        ).usage
    }

    func handleStreamGenerateContentResult(
        model: String,
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)],
        forwardedSessionID: String? = nil
    ) async -> (usage: StreamUsage, status: HTTPResponseStatus) {
        guard
            let body,
            let request = try? JSONCoding.decode(GeminiModels.GenerateContentRequest.self, from: body) else
        {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return (Self.zeroUsage, .ok)
        }

        let openAIRequest = GeminiFormatMapper.geminiRequestToOpenAI(request, model: model)
            .with(forwardedSessionID: forwardedSessionID)
        let bp = await modelService.backpressureHeaders()
        let session = StreamSession(
            request: openAIRequest,
            priority: priority,
            bp: bp,
            corsHeaders: corsHeaders,
            context: context,
            eventLoop: eventLoop
        )
        let service = modelService

        return await withTaskGroup(of: (usage: StreamUsage, status: HTTPResponseStatus).self) { group in
            group.addTask {
                await Self.openAndDrainGeminiStream(service: service, session: session)
            }
            group.addTask {
                try? await ChannelLiveness.awaitDisconnect(context: context, eventLoop: eventLoop)
                return (StreamUsage(cancelled: true), Self.clientClosedStatus)
            }
            let result = await group.next() ?? (Self.zeroUsage, .ok)
            group.cancelAll()
            return result
        }
    }

    private static func openAndDrainGeminiStream(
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

        guard !Task.isCancelled else {
            return (StreamUsage(cancelled: true), Self.clientClosedStatus)
        }
        SSEStream.writeHeaders(
            context: session.context,
            eventLoop: session.eventLoop,
            corsHeaders: session.corsHeaders + session.bp.headers
        )
        let usage = await Self.drainGeminiStream(
            stream,
            bp: session.bp,
            context: session.context,
            eventLoop: session.eventLoop
        )
        return (usage, .ok)
    }

    private static func drainGeminiStream(
        _ stream: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>,
        bp: BackpressureHeaders,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop
    ) async -> StreamUsage {
        var writer = GeminiSSEWriter(context: context, eventLoop: eventLoop)
        do {
            for try await chunk in stream {
                if let usage = chunk.usage {
                    writer.promptTokens = usage.promptTokens
                    writer.completionTokens = usage.completionTokens
                    writer.totalTokens = usage.totalTokens
                }
                for choice in chunk.choices {
                    guard writer.emit(choice: choice) else {
                        return writer.finishOrCancel()
                    }
                    if let reason = choice.finishReason {
                        writer.finishReason = reason
                    }
                }
            }
            return writer.emitFinalStop()
        } catch is CancellationError {
            return writer.cancelledUsage()
        } catch SchedulerError.queueFull {
            SSEStream.writeError(
                "Server queue is full. Retry after \(bp.retryAfterSeconds) seconds.",
                context: context,
                eventLoop: eventLoop
            )
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return Self.zeroUsage
        } catch {
            SSEStream.writeError(errorMessage(error), context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return Self.zeroUsage
        }
    }

    private static func writeJSONError(
        status: HTTPResponseStatus,
        payload: String,
        headers: [(String, String)],
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop
    ) {
        eventLoop.execute {
            let ctx = context.value
            guard ctx.channel.isActive else { return }
            var nioHeaders = HTTPHeaders(headers)
            nioHeaders.replaceOrAdd(name: "Content-Type", value: "application/json")
            nioHeaders.add(name: "Content-Length", value: String(payload.utf8.count))
            nioHeaders.replaceOrAdd(name: "Connection", value: "close")
            let head = HTTPResponseHead(version: .http1_1, status: status, headers: nioHeaders)
            var buffer = ctx.channel.allocator.buffer(capacity: payload.utf8.count)
            buffer.writeString(payload)
            ctx.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
            ctx.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
            ctx.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil as HTTPHeaders?)))
                .whenComplete { _ in context.value.close(promise: nil) }
        }
    }
}

private struct GeminiSSEWriter {
    let context: NIOLoopBound<ChannelHandlerContext>
    let eventLoop: EventLoop
    var promptTokens: Int?
    var completionTokens: Int?
    var totalTokens: Int?
    var outputTokens = 0
    var finishReason: String?

    mutating func emit(choice: OpenAIModels.ChunkChoice) -> Bool {
        if let content = choice.delta.content, !content.isEmpty {
            let chunk = GeminiModels.StreamChunk(
                candidates: [GeminiModels.Candidate(
                    content: GeminiModels.Content(role: "model", parts: [GeminiModels.Part(text: content)]),
                    finishReason: nil
                )]
            )
            guard SSEStream.writeChunk(chunk, context: context, eventLoop: eventLoop) else {
                return false
            }
            outputTokens += 1
        }
        if let toolCalls = choice.delta.toolCalls, !toolCalls.isEmpty {
            let parts = toolCalls.map {
                GeminiModels.Part(functionCall: GeminiModels.FunctionCall(
                    name: $0.function.name,
                    args: $0.function.arguments
                ))
            }
            let chunk = GeminiModels.StreamChunk(
                candidates: [GeminiModels.Candidate(
                    content: GeminiModels.Content(role: "model", parts: parts),
                    finishReason: nil
                )]
            )
            return SSEStream.writeChunk(chunk, context: context, eventLoop: eventLoop)
        }
        return true
    }

    private var usageMetadata: GeminiModels.UsageMetadata? {
        guard promptTokens != nil || completionTokens != nil || totalTokens != nil else { return nil }
        return GeminiModels.UsageMetadata(
            promptTokenCount: promptTokens,
            candidatesTokenCount: completionTokens,
            totalTokenCount: totalTokens ?? ((promptTokens ?? 0) + (completionTokens ?? 0))
        )
    }

    func emitFinalStop() -> GeminiHandler.StreamUsage {
        let finalChunk = GeminiModels.StreamChunk(
            candidates: [GeminiModels.Candidate(
                content: GeminiModels.Content(role: "model", parts: []),
                finishReason: Self.geminiFinishReason(for: finishReason)
            )],
            usageMetadata: usageMetadata
        )
        guard SSEStream.writeChunk(finalChunk, context: context, eventLoop: eventLoop) else {
            return finishOrCancel()
        }
        SSEStream.writeDone(context: context, eventLoop: eventLoop)
        return GeminiHandler.StreamUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens ?? outputTokens
        )
    }

    func finishOrCancel() -> GeminiHandler.StreamUsage {
        SSEStream.writeDone(context: context, eventLoop: eventLoop)
        return GeminiHandler.StreamUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens ?? outputTokens,
            cancelled: Task.isCancelled
        )
    }

    func cancelledUsage() -> GeminiHandler.StreamUsage {
        GeminiHandler.StreamUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens ?? outputTokens,
            cancelled: true
        )
    }

    private static func geminiFinishReason(for reason: String?) -> String {
        switch reason {
        case "stop", "tool_calls", nil: "STOP"
        case "length": "MAX_TOKENS"
        case let other?: other.uppercased()
        }
    }
}
