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

    public func handleGenerateContent(
        model: String,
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

        guard let request = try? JSONCoding.decode(GeminiModels.GenerateContentRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid Gemini request body"), [])
        }

        let openAIRequest = GeminiFormatMapper.geminiRequestToOpenAI(request, model: model)

        let bp = await modelService.backpressureHeaders()

        do {
            let response = try await modelService.completeChat(request: openAIRequest, priority: priority)
            let geminiResponse = GeminiFormatMapper.openAIToGeminiResponse(response)
            return try (.ok, JSONCoding.encodeString(geminiResponse), bp.headers)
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
    public func handleStreamGenerateContent(
        model: String,
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)]
    ) async -> (promptTokens: Int?, completionTokens: Int?) {
        guard
            let body,
            let request = try? JSONCoding.decode(GeminiModels.GenerateContentRequest.self, from: body) else
        {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return (nil, nil)
        }

        let openAIRequest = GeminiFormatMapper.geminiRequestToOpenAI(request, model: model)

        let bp = await modelService.backpressureHeaders()
        SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders + bp.headers)

        do {
            let stream = try await modelService.streamChat(request: openAIRequest, priority: priority)
            var promptTokens: Int?
            var completionTokens: Int?
            var outputTokens = 0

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
                            return (promptTokens, completionTokens ?? outputTokens)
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
                            return (promptTokens, completionTokens ?? outputTokens)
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
                            return (promptTokens, completionTokens ?? outputTokens)
                        }
                        SSEStream.writeDone(context: context, eventLoop: eventLoop)
                        return (promptTokens, completionTokens ?? outputTokens)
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
                return (promptTokens, completionTokens ?? outputTokens)
            }
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return (promptTokens, completionTokens ?? outputTokens)
        } catch SchedulerError.queueFull {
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
        return #"{"error":{"code":400,"message":"\#(escaped)","status":"INVALID_ARGUMENT"}}"#
    }
}
