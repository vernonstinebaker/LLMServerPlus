import Foundation
import LLMServerModels
import NIOCore
import NIOHTTP1

struct ChatRequestMetadata: Decodable, Sendable {
    let model: String?
    let stream: Bool

    enum CodingKeys: String, CodingKey {
        case model
        case stream
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        model = try container.decodeIfPresent(String.self, forKey: .model)
        stream = try container.decodeIfPresent(Bool.self, forKey: .stream) ?? false
    }
}

extension RequestHandler {
    func handleChat(
        _ route: Router.ChatRoute,
        request: RouteRequestContext,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        let priority = RequestPriority(headerValue: request.head.headers.first(name: "X-Request-Priority") ?? "normal")
        let sessionID = ConversationSessionHeader.resolve(request.head.headers)
        switch route {
        case .embeddings:
            return await handleEmbeddings(bodyData: request.bodyData, priority: priority, log: &log)
        case .openAIChat:
            return await handleOpenAIChat(request: request, priority: priority, sessionID: sessionID, log: &log)
        case .anthropicMessages:
            return await handleAnthropicChat(request: request, priority: priority, sessionID: sessionID, log: &log)
        case let .geminiGenerateContent(model):
            return await handleGeminiGenerate(
                model: model,
                request: request,
                priority: priority,
                sessionID: sessionID,
                log: &log
            )
        case let .geminiStreamGenerateContent(model):
            return await handleGeminiStream(
                model: model,
                request: request,
                priority: priority,
                sessionID: sessionID,
                log: &log
            )
        }
    }

    private func handleEmbeddings(
        bodyData: Data?,
        priority: RequestPriority,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        let metadata = bodyData.flatMap { try? JSONCoding.decode(ChatRequestMetadata.self, from: $0) }
        log.model = metadata?.model
        let (status, json, extraHeaders) = await openAIHandler.handleEmbeddings(body: bodyData, priority: priority)
        log.status = status
        if
            status == .ok,
            let response = try? JSONCoding.decode(OpenAIModels.EmbeddingResponse.self, from: Data(json.utf8))
        {
            log.promptTokens = response.usage.promptTokens
            log.completionTokens = response.usage.completionTokens
        }
        return .json(status: status, body: json, extraHeaders: extraHeaders)
    }

    private func handleOpenAIChat(
        request: RouteRequestContext,
        priority: RequestPriority,
        sessionID: String?,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        let metadata = request.bodyData.flatMap {
            try? JSONCoding.decode(ChatRequestMetadata.self, from: $0)
        }
        log.model = metadata?.model
        let isStreaming = metadata?.stream ?? false
        log.stream = isStreaming ? .streaming : .nonStreaming
        if isStreaming {
            let streamUsage = await openAIHandler.handleChatCompletionStream(
                body: request.bodyData,
                priority: priority,
                context: request.ctxBound,
                eventLoop: request.loop,
                corsHeaders: request.corsHeaders,
                forwardedSessionID: sessionID
            )
            log.promptTokens = streamUsage.promptTokens
            log.completionTokens = streamUsage.completionTokens
            log.queueWaitMs = streamUsage.queueWaitMs
            log.rejectedToolCalls = streamUsage.rejectedToolCalls.flatMap { $0 > 0 ? $0 : nil }
            log.finishReason = streamUsage.finishReason
            applyCancellation(
                cancelled: streamUsage.cancelled,
                closedStatus: OpenAIHandler.clientClosedStatus,
                log: &log
            )
            recordTPS(completionTokens: streamUsage.completionTokens, startedAt: request.requestStart, log: &log)
            request.loop.execute { request.ctxBound.value.close(promise: nil) }
            return .handled
        }
        let (status, json, extraHeaders) = await openAIHandler.handleChatCompletionWithHeaders(
            body: request.bodyData,
            priority: priority,
            context: request.ctxBound,
            eventLoop: request.loop,
            forwardedSessionID: sessionID
        )
        recordOpenAIResponseLog(
            status: status,
            json: json,
            startedAt: request.requestStart,
            log: &log
        )
        return .json(status: status, body: json, extraHeaders: extraHeaders)
    }

    private func handleAnthropicChat(
        request: RouteRequestContext,
        priority: RequestPriority,
        sessionID: String?,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        let metadata = request.bodyData.flatMap {
            try? JSONCoding.decode(ChatRequestMetadata.self, from: $0)
        }
        log.model = metadata?.model
        let isStreaming = metadata?.stream ?? false
        log.stream = isStreaming ? .streaming : .nonStreaming
        if isStreaming {
            let result = await anthropicHandler.handleMessagesStreamResult(
                body: request.bodyData,
                priority: priority,
                context: request.ctxBound,
                eventLoop: request.loop,
                corsHeaders: request.corsHeaders,
                forwardedSessionID: sessionID
            )
            log.status = result.status
            log.promptTokens = result.usage.promptTokens
            log.completionTokens = result.usage.completionTokens
            applyCancellation(
                cancelled: result.usage.cancelled,
                closedStatus: AnthropicHandler.clientClosedStatus,
                log: &log
            )
            recordTPS(completionTokens: result.usage.completionTokens, startedAt: request.requestStart, log: &log)
            if result.status == .ok {
                request.loop.execute { request.ctxBound.value.close(promise: nil) }
            }
            return .handled
        }
        let result = await anthropicHandler.handleMessagesResult(
            body: request.bodyData,
            priority: priority,
            context: request.ctxBound,
            eventLoop: request.loop,
            forwardedSessionID: sessionID
        )
        recordAnthropicResponseLog(
            status: result.status,
            response: result.response,
            startedAt: request.requestStart,
            log: &log
        )
        return .json(status: result.status, body: result.json, extraHeaders: result.headers)
    }

    private func handleGeminiGenerate(
        model: String,
        request: RouteRequestContext,
        priority: RequestPriority,
        sessionID: String?,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        log.model = model
        log.stream = .nonStreaming
        let result = await geminiHandler.handleGenerateContentResult(
            model: model,
            body: request.bodyData,
            priority: priority,
            context: request.ctxBound,
            eventLoop: request.loop,
            forwardedSessionID: sessionID
        )
        log.status = result.status
        if result.status.code == GeminiHandler.clientClosedStatus.code {
            log.finishReason = "cancelled"
            return .json(status: result.status, body: result.json, extraHeaders: result.headers)
        }
        if let resp = result.response {
            log.promptTokens = resp.usageMetadata?.promptTokenCount
            log.completionTokens = resp.usageMetadata?.candidatesTokenCount
            log.finishReason = resp.candidates?.first?.finishReason
            recordTPS(
                completionTokens: resp.usageMetadata?.candidatesTokenCount,
                startedAt: request.requestStart,
                log: &log
            )
        }
        return .json(status: result.status, body: result.json, extraHeaders: result.headers)
    }

    private func handleGeminiStream(
        model: String,
        request: RouteRequestContext,
        priority: RequestPriority,
        sessionID: String?,
        log: inout RequestLogContext
    ) async -> HTTPResponseOutcome {
        log.model = model
        log.stream = .streaming
        let result = await geminiHandler.handleStreamGenerateContentResult(
            model: model,
            body: request.bodyData,
            priority: priority,
            context: request.ctxBound,
            eventLoop: request.loop,
            corsHeaders: request.corsHeaders,
            forwardedSessionID: sessionID
        )
        log.status = result.status
        log.promptTokens = result.usage.promptTokens
        log.completionTokens = result.usage.completionTokens
        applyCancellation(
            cancelled: result.usage.cancelled,
            closedStatus: GeminiHandler.clientClosedStatus,
            log: &log
        )
        recordTPS(completionTokens: result.usage.completionTokens, startedAt: request.requestStart, log: &log)
        if result.status == .ok {
            request.loop.execute { request.ctxBound.value.close(promise: nil) }
        }
        return .handled
    }

    private func recordOpenAIResponseLog(
        status: HTTPResponseStatus,
        json: String,
        startedAt: Date,
        log: inout RequestLogContext
    ) {
        log.status = status
        if status.code == OpenAIHandler.clientClosedStatus.code {
            log.finishReason = "cancelled"
            return
        }
        guard
            status == .ok,
            let resp = try? JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: Data(json.utf8)) else
        {
            return
        }
        log.model = resp.model
        log.promptTokens = resp.usage?.promptTokens
        log.completionTokens = resp.usage?.completionTokens
        log.finishReason = resp.choices.first?.finishReason
        log.queueWaitMs = resp.usage?.xQueueWaitMs
        log.rejectedToolCalls = resp.usage?.xRejectedToolCalls.flatMap { $0 > 0 ? $0 : nil }
        recordTPS(completionTokens: resp.usage?.completionTokens, startedAt: startedAt, log: &log)
    }

    private func recordAnthropicResponseLog(
        status: HTTPResponseStatus,
        response: AnthropicModels.MessagesResponse?,
        startedAt: Date,
        log: inout RequestLogContext
    ) {
        log.status = status
        if status.code == AnthropicHandler.clientClosedStatus.code {
            log.finishReason = "cancelled"
            return
        }
        guard let response else { return }
        log.promptTokens = response.usage.inputTokens
        log.completionTokens = response.usage.outputTokens
        log.finishReason = response.stopReason
        recordTPS(completionTokens: response.usage.outputTokens, startedAt: startedAt, log: &log)
    }

    private func applyCancellation(
        cancelled: Bool,
        closedStatus: HTTPResponseStatus,
        log: inout RequestLogContext
    ) {
        guard cancelled else { return }
        log.status = closedStatus
        log.finishReason = "cancelled"
    }

    private func recordTPS(completionTokens: Int?, startedAt: Date, log: inout RequestLogContext) {
        guard let count = completionTokens, count > 0 else { return }
        let elapsed = Date().timeIntervalSince(startedAt)
        if elapsed > 0 {
            log.tokensPerSecond = Double(count) / elapsed
        }
    }
}
