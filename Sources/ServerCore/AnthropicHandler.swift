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

    static let zeroUsage = StreamUsage()

    /// 499: the client closed the connection before the response was finished.
    static let clientClosedStatus = ChannelLiveness.clientClosedStatus

    let modelService: any ModelService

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
        let result = await handleMessagesResult(
            body: body,
            priority: priority,
            context: context,
            eventLoop: eventLoop,
            forwardedSessionID: forwardedSessionID
        )
        return (result.status, result.json, result.headers)
    }

    func handleMessagesResult(
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>? = nil,
        eventLoop: EventLoop? = nil,
        forwardedSessionID: String? = nil
    ) async -> (
        status: HTTPResponseStatus,
        json: String,
        headers: [(String, String)],
        response: AnthropicModels.MessagesResponse?
    ) {
        guard let body else {
            return (.badRequest, Self.errorJSON("Missing request body"), [], nil)
        }

        guard let request = try? JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: body) else {
            return (.badRequest, Self.errorJSON("Invalid Anthropic request body"), [], nil)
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
            return try (.ok, JSONCoding.encodeString(anthropicResponse), bp.headers, anthropicResponse)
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

    static func errorJSON(_ message: String, status: HTTPResponseStatus = .badRequest) -> String {
        let escaped = SSEStream.jsonEscape(message)
        let errorType = switch status {
        case .notFound: "not_found_error"
        case .tooManyRequests: "rate_limit_error"
        case .serviceUnavailable: "overloaded_error"
        case .badRequest, .payloadTooLarge, Self.clientClosedStatus: "invalid_request_error"
        default: "api_error"
        }
        return #"{"type":"error","error":{"type":"\#(errorType)","message":"\#(escaped)"}}"#
    }

    static func writeJSONError(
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
