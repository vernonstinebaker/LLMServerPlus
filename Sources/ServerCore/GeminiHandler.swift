import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1
import Providers

public struct GeminiHandler {
    private let modelService: any ModelService

    public init(modelService: any ModelService) {
        self.modelService = modelService
    }

    public func handleGenerateContent(model: String, body: Data?) async -> (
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

        let bp = await modelService.backpressureHeaders()

        do {
            let response = try await modelService.completeChat(request: openAIRequest)
            let geminiResponse = GeminiFormatMapper.openAIToGeminiResponse(response)
            return try (.ok, JSONCoding.encodeString(geminiResponse), bp.headers)
        } catch SchedulerError.queueFull {
            return (
                .tooManyRequests,
                errorJSON("Server queue is full. Retry after \(bp.retryAfterSeconds) seconds."),
                bp.withRetryAfter
            )
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription), bp.headers)
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    public func handleStreamGenerateContent(
        model: String,
        body: Data?,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)]
    ) async {
        guard
            let body,
            let request = try? JSONCoding.decode(GeminiModels.GenerateContentRequest.self, from: body) else
        {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return
        }

        let openAIRequest = GeminiFormatMapper.geminiRequestToOpenAI(request, model: model)

        let bp = await modelService.backpressureHeaders()
        SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders + bp.headers)

        do {
            let stream = try await modelService.streamChat(request: openAIRequest)

            for try await chunk in stream {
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
                            return
                        }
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
                            return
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
                            return
                        }
                        SSEStream.writeDone(context: context, eventLoop: eventLoop)
                        return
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
                return
            }
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
        } catch SchedulerError.queueFull {
            SSEStream.writeError(
                "Server queue is full. Retry after \(bp.retryAfterSeconds) seconds.",
                context: context,
                eventLoop: eventLoop
            )
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
        } catch {
            SSEStream.writeError(error.localizedDescription, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
        }
    }

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"error":{"code":400,"message":"\#(escaped)","status":"INVALID_ARGUMENT"}}"#
    }
}
