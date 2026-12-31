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
        let result = await handleGenerateContentResult(
            model: model,
            body: body,
            priority: priority,
            context: context,
            eventLoop: eventLoop,
            forwardedSessionID: forwardedSessionID
        )
        return (result.status, result.json, result.headers)
    }

    func handleGenerateContentResult(
        model: String,
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>? = nil,
        eventLoop: EventLoop? = nil,
        forwardedSessionID: String? = nil
    ) async -> (
        status: HTTPResponseStatus,
        json: String,
        headers: [(String, String)],
        response: GeminiModels.GenerateContentResponse?
    ) {
        guard let body else {
            return (.badRequest, Self.errorJSON("Missing request body", status: .badRequest), [], nil)
        }
        guard let request = try? JSONCoding.decode(GeminiModels.GenerateContentRequest.self, from: body) else {
            return (.badRequest, Self.errorJSON("Invalid Gemini request body", status: .badRequest), [], nil)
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
            return try (.ok, JSONCoding.encodeString(geminiResponse), bp.headers, geminiResponse)
        } catch {
            let mapped = Self.mapError(error, bp: bp)
            return (mapped.status, mapped.json, mapped.headers, nil)
        }
    }

    static func mapError(
        _ error: Error,
        bp: BackpressureHeaders
    ) -> (status: HTTPResponseStatus, json: String, headers: [(String, String)]) {
        if error is CancellationError {
            return (
                clientClosedStatus,
                errorJSON("Client closed the request", status: clientClosedStatus),
                bp.headers
            )
        }
        if case SchedulerError.queueFull = error {
            return (
                .tooManyRequests,
                errorJSON(
                    "Server queue is full. Retry after \(bp.retryAfterSeconds) seconds.",
                    status: .tooManyRequests
                ),
                bp.withRetryAfter
            )
        }
        if let capabilityError = error as? RemoteCapabilityError {
            return (.badRequest, errorJSON(errorMessage(capabilityError), status: .badRequest), bp.headers)
        }
        if let schedulerError = error as? SchedulerError, let status = schedulerError.admissionStatus {
            let message = schedulerError.admissionMessage ?? errorMessage(schedulerError)
            return (status, errorJSON(message, status: status), bp.headers)
        }
        if let mlxError = error as? MLXServiceError, mlxError.isModelNotFound {
            return (.notFound, errorJSON(errorMessage(mlxError), status: .notFound), bp.headers)
        }
        return (.internalServerError, errorJSON(errorMessage(error), status: .internalServerError), bp.headers)
    }

    static func errorJSON(_ message: String, status: HTTPResponseStatus) -> String {
        let escaped = SSEStream.jsonEscape(message)
        let geminiStatus = switch status {
        case .badRequest, .payloadTooLarge: "INVALID_ARGUMENT"
        case .notFound: "NOT_FOUND"
        case .tooManyRequests: "RESOURCE_EXHAUSTED"
        case .serviceUnavailable: "UNAVAILABLE"
        case Self.clientClosedStatus: "CANCELLED"
        default: "INTERNAL"
        }
        return #"{"error":{"code":\#(status.code),"message":"\#(escaped)","status":"\#(geminiStatus)"}}"#
    }
}
