import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1
import Providers

public struct GeminiHandler {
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

    public func handleGenerateContent(
        model: String,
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

        guard let request = try? JSONCoding.decode(GeminiModels.GenerateContentRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid Gemini request body"), [])
        }

        let openAIRequest = GeminiFormatMapper.geminiRequestToOpenAI(request, model: model)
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
            let geminiResponse = GeminiFormatMapper.openAIToGeminiResponse(response)
            return try (.ok, JSONCoding.encodeString(geminiResponse), bp.headers)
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
                guard
                    let stream = try? await service.streamChat(request: openAIRequest, priority: priority) else { return Self.zeroUsage }
                return await Self.drainGeminiStream(
                    stream,
                    bp: bp,
                    context: context,
                    eventLoop: eventLoop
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

    // swiftlint:disable:next cyclomatic_complexity
    private static func drainGeminiStream(
        _ stream: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>,
        bp: BackpressureHeaders,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop
    ) async -> StreamUsage {
        var promptTokens: Int?
        var completionTokens: Int?
        var outputTokens = 0

        do {
            for try await chunk in stream {
                if let usage = chunk.usage {
                    promptTokens = usage.promptTokens
                    completionTokens = usage.completionTokens
                }

                for choice in chunk.choices {
                    if let content = choice.delta.content, !content.isEmpty {
                        let streamChunk = GeminiModels.StreamChunk(
                            candidates: [GeminiModels.Candidate(
                                content: GeminiModels.Content(role: "model", parts: [GeminiModels.Part(text: content)]),
                                finishReason: nil
                            )]
                        )
                        guard SSEStream.writeChunk(streamChunk, context: context, eventLoop: eventLoop) else {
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
                        let parts = toolCalls.map { tc in
                            GeminiModels.Part(functionCall: GeminiModels.FunctionCall(
                                name: tc.function.name,
                                args: tc.function.arguments
                            ))
                        }
                        let streamChunk = GeminiModels.StreamChunk(
                            candidates: [GeminiModels.Candidate(
                                content: GeminiModels.Content(role: "model", parts: parts),
                                finishReason: nil
                            )]
                        )
                        guard SSEStream.writeChunk(streamChunk, context: context, eventLoop: eventLoop) else {
                            SSEStream.writeDone(context: context, eventLoop: eventLoop)
                            return StreamUsage(
                                promptTokens: promptTokens,
                                completionTokens: completionTokens ?? outputTokens,
                                cancelled: Task.isCancelled
                            )
                        }
                    }
                    if choice.finishReason != nil {
                        let finalChunk = GeminiModels.StreamChunk(
                            candidates: [GeminiModels.Candidate(
                                content: GeminiModels.Content(role: "model", parts: []),
                                finishReason: "STOP"
                            )]
                        )
                        guard SSEStream.writeChunk(finalChunk, context: context, eventLoop: eventLoop) else {
                            SSEStream.writeDone(context: context, eventLoop: eventLoop)
                            return StreamUsage(
                                promptTokens: promptTokens,
                                completionTokens: completionTokens ?? outputTokens,
                                cancelled: Task.isCancelled
                            )
                        }
                        SSEStream.writeDone(context: context, eventLoop: eventLoop)
                        return StreamUsage(
                            promptTokens: promptTokens,
                            completionTokens: completionTokens ?? outputTokens
                        )
                    }
                }
            }

            let finalChunk = GeminiModels.StreamChunk(
                candidates: [GeminiModels.Candidate(
                    content: GeminiModels.Content(role: "model", parts: []),
                    finishReason: "STOP"
                )]
            )
            guard SSEStream.writeChunk(finalChunk, context: context, eventLoop: eventLoop) else {
                SSEStream.writeDone(context: context, eventLoop: eventLoop)
                return StreamUsage(
                    promptTokens: promptTokens,
                    completionTokens: completionTokens ?? outputTokens,
                    cancelled: Task.isCancelled
                )
            }
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return StreamUsage(
                promptTokens: promptTokens,
                completionTokens: completionTokens ?? outputTokens
            )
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
    }

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"error":{"code":400,"message":"\#(escaped)","status":"INVALID_ARGUMENT"}}"#
    }
}
