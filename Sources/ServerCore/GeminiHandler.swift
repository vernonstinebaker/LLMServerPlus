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

    static let zeroUsage = StreamUsage()
    static let clientClosedStatus = ChannelLiveness.clientClosedStatus

    let modelService: any ModelService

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

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"error":{"code":400,"message":"\#(escaped)","status":"INVALID_ARGUMENT"}}"#
    }
}
