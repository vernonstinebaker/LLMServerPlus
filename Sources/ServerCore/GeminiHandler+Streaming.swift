import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1
import Providers

extension GeminiHandler {
    public func handleStreamGenerateContent(
        model: String,
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)],
        forwardedSessionID: String? = nil
    ) async -> StreamUsage {
        guard
            let body,
            let request = try? JSONCoding.decode(GeminiModels.GenerateContentRequest.self, from: body) else
        {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return Self.zeroUsage
        }

        let openAIRequest = GeminiFormatMapper.geminiRequestToOpenAI(request, model: model)
            .with(forwardedSessionID: forwardedSessionID)
        let bp = await modelService.backpressureHeaders()
        SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders + bp.headers)

        let isChannelActive = ChannelLiveness.liveness(context: context, eventLoop: eventLoop)
        let service = modelService

        return await withTaskGroup(of: StreamUsage.self) { group in
            group.addTask {
                guard let stream = try? await service.streamChat(request: openAIRequest, priority: priority) else {
                    return Self.zeroUsage
                }
                return await Self.drainGeminiStream(stream, bp: bp, context: context, eventLoop: eventLoop)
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
                }
                for choice in chunk.choices {
                    guard writer.emit(choice: choice) else {
                        return writer.finishOrCancel()
                    }
                    if choice.finishReason != nil {
                        return writer.emitFinalStop()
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
            SSEStream.writeError(error.localizedDescription, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return Self.zeroUsage
        }
    }
}

private struct GeminiSSEWriter {
    let context: NIOLoopBound<ChannelHandlerContext>
    let eventLoop: EventLoop
    var promptTokens: Int?
    var completionTokens: Int?
    var outputTokens = 0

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

    func emitFinalStop() -> GeminiHandler.StreamUsage {
        let finalChunk = GeminiModels.StreamChunk(
            candidates: [GeminiModels.Candidate(
                content: GeminiModels.Content(role: "model", parts: []),
                finishReason: "STOP"
            )]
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
}
