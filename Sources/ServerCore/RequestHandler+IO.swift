import Foundation
import LLMServerModels
import NIOCore
import NIOHTTP1

struct RequestHandlerDependencies: @unchecked Sendable {
    let modelService: any ModelService
    let config: ServerConfig
    var mcpService: (any MCPService)?
    var logStore: RequestLogStore?
    var inferenceLogStore: RequestLogStore?
    var configMutator: (@Sendable (ServerConfig) async throws -> ServerConfig)?
    var shutdownHandler: (@Sendable () async -> Void)?
    var reloadHandler: (@Sendable () async throws -> Void)?
    var processTerminator: (@Sendable () -> Void)?
    var localModelLister: (@Sendable () async -> [ModelInfo])?
    var diagnosticModelLister: (@Sendable () async -> [ModelInfo])?
    var remoteModelLister: (@Sendable () async -> [ModelInfo])?
    var remoteProviderLister: (@Sendable (String) async -> [ModelInfo])?
    var remoteModelCounter: (@Sendable () async -> Int)?
    var configProvider: (@Sendable () -> ServerConfig)?
    var diskLoader: (@Sendable () -> ServerConfig?)?
    var mcpServiceProvider: (@Sendable () -> (any MCPService)?)?
    var processStartTime: Double = Date().timeIntervalSince1970
}

enum HTTPResponseOutcome {
    case json(status: HTTPResponseStatus, body: String, extraHeaders: [(String, String)] = [])
    case text(status: HTTPResponseStatus, contentType: String, body: String, extraHeaders: [(String, String)] = [])
    case empty(status: HTTPResponseStatus)
    case shutdown(status: HTTPResponseStatus, body: String)
    case handled
}

enum StreamMode {
    case streaming
    case nonStreaming

    var isStreaming: Bool {
        self == .streaming
    }
}

struct RouteRequestContext {
    let head: HTTPRequestHead
    let bodyData: Data?
    let ctxBound: NIOLoopBound<ChannelHandlerContext>
    let loop: EventLoop
    let corsHeaders: [(String, String)]
    let closeAfter: Bool
    let requestStart: Date
}

enum InboundParseState {
    case idle
    case collecting(head: HTTPRequestHead, buffer: ByteBuffer)
    case rejected
}

struct QueuedRequest {
    let head: HTTPRequestHead
    let bodyData: Data?
    let corsHeaders: [(String, String)]
    let path: String
    let route: Router.Route
    let closeAfter: Bool
    let requestStart: Date
    let peerAddress: String?
    let ctxBound: NIOLoopBound<ChannelHandlerContext>
    let loop: EventLoop

    var routeContext: RouteRequestContext {
        RouteRequestContext(
            head: head,
            bodyData: bodyData,
            ctxBound: ctxBound,
            loop: loop,
            corsHeaders: corsHeaders,
            closeAfter: closeAfter,
            requestStart: requestStart
        )
    }
}

final class RequestChannelState {
    var parseState: InboundParseState = .idle
    var runningTask: Task<Void, Never>?
    var pending: [QueuedRequest] = []
    var channelCancelled = false
}

struct RequestLogContext {
    var status: HTTPResponseStatus = .ok
    var model: String?
    var promptTokens: Int?
    var completionTokens: Int?
    var tokensPerSecond: Double?
    var finishReason: String?
    var queueWaitMs: Double?
    var peerAddress: String?
    var userAgent: String?
    var bodyBytes: Int?
    var stream: StreamMode?
    var rejectedToolCalls: Int?
    var shouldLog = true
    var isInference = false
}

extension RequestHandler {
    func startNextQueuedRequest() {
        let state = stateRef.value
        guard !state.channelCancelled, state.runningTask == nil, !state.pending.isEmpty else { return }
        let work = state.pending.removeFirst()
        guard work.ctxBound.value.channel.isActive else {
            state.pending.removeAll()
            return
        }
        let task = Task {
            var log = RequestLogContext(
                peerAddress: work.peerAddress,
                userAgent: work.head.headers.first(name: "User-Agent"),
                bodyBytes: work.bodyData?.count
            )
            let outcome = await self.dispatchRoute(work.route, request: work.routeContext, log: &log)
            self.deliver(outcome, request: work)
            await self.recordLog(log, request: work)
            work.loop.execute {
                self.stateRef.value.runningTask = nil
                self.startNextQueuedRequest()
            }
        }
        stateRef.value.runningTask = task
    }

    private func recordLog(_ log: RequestLogContext, request: QueuedRequest) async {
        guard let store = logStore, log.shouldLog else { return }
        let entry = RequestLogEntry(
            method: request.head.method.rawValue,
            path: request.path,
            statusCode: Int(log.status.code),
            durationMs: Date().timeIntervalSince(request.requestStart) * 1000,
            model: log.model,
            promptTokens: log.promptTokens,
            completionTokens: log.completionTokens,
            tokensPerSecond: log.tokensPerSecond,
            finishReason: log.finishReason,
            queueWaitMs: log.queueWaitMs,
            peerAddress: log.peerAddress,
            userAgent: log.userAgent,
            bodyBytes: log.bodyBytes,
            stream: log.stream?.isStreaming,
            rejectedToolCalls: log.rejectedToolCalls
        )
        await store.append(entry)
        if let inferenceStore = inferenceLogStore, log.isInference {
            await inferenceStore.append(entry)
        }
    }

    func deliver(_ outcome: HTTPResponseOutcome, request: QueuedRequest) {
        switch outcome {
        case let .json(status, body, extraHeaders):
            request.loop.execute {
                let ctx = request.ctxBound.value
                guard ctx.channel.isActive else { return }
                self.writeResponse(
                    context: ctx,
                    status: status,
                    headers: request.corsHeaders + extraHeaders,
                    body: body,
                    isJSON: true,
                    closeAfter: request.closeAfter
                )
            }
        case let .text(status, contentType, body, extraHeaders):
            request.loop.execute {
                let ctx = request.ctxBound.value
                guard ctx.channel.isActive else { return }
                self.writeResponse(
                    context: ctx,
                    status: status,
                    headers: request.corsHeaders + extraHeaders,
                    body: body,
                    contentType: contentType,
                    closeAfter: request.closeAfter
                )
            }
        case let .empty(status):
            request.loop.execute {
                let ctx = request.ctxBound.value
                guard ctx.channel.isActive else { return }
                self.respond(
                    context: ctx,
                    status: status,
                    headers: request.corsHeaders,
                    body: "",
                    closeAfter: request.closeAfter
                )
            }
        case let .shutdown(status, body):
            sendShutdownResponse(
                status: status,
                body: body,
                corsHeaders: request.corsHeaders,
                loop: request.loop,
                ctxBound: request.ctxBound
            )
        case .handled:
            break
        }
    }

    private func sendShutdownResponse(
        status: HTTPResponseStatus,
        body: String,
        corsHeaders: [(String, String)],
        loop: EventLoop,
        ctxBound: NIOLoopBound<ChannelHandlerContext>
    ) {
        guard let terminator = processTerminator else {
            loop.execute {
                let ctx = ctxBound.value
                guard ctx.channel.isActive else { return }
                self.writeResponse(
                    context: ctx,
                    status: status,
                    headers: corsHeaders,
                    body: body,
                    isJSON: true,
                    closeAfter: true
                )
            }
            return
        }
        loop.execute {
            let ctx = ctxBound.value
            guard ctx.channel.isActive else {
                terminator()
                return
            }
            self.writeResponse(
                context: ctx,
                status: status,
                headers: corsHeaders,
                body: body,
                isJSON: true,
                closeAfter: true,
                onClosed: terminator
            )
        }
    }

    func respond(
        context: ChannelHandlerContext,
        status: HTTPResponseStatus,
        headers: [(String, String)],
        body: String,
        isJSON: Bool = false,
        closeAfter: Bool
    ) {
        guard context.channel.isActive else { return }
        writeResponse(
            context: context,
            status: status,
            headers: headers,
            body: body,
            isJSON: isJSON,
            closeAfter: closeAfter
        )
    }

    func writeResponse(
        context: ChannelHandlerContext,
        status: HTTPResponseStatus,
        headers: [(String, String)],
        body: String,
        isJSON: Bool = false,
        contentType: String? = nil,
        closeAfter: Bool,
        onClosed: (@Sendable () -> Void)? = nil
    ) {
        let loopBoundContext = context.loopBound
        var responseHead = HTTPResponseHead(version: .http1_1, status: status)
        var nioHeaders = HTTPHeaders()
        for (name, value) in headers {
            nioHeaders.add(name: name, value: value)
        }
        if let contentType {
            nioHeaders.replaceOrAdd(name: "Content-Type", value: contentType)
        } else if isJSON {
            nioHeaders.replaceOrAdd(name: "Content-Type", value: "application/json")
        }
        nioHeaders.add(name: "Content-Length", value: String(body.utf8.count))
        nioHeaders.replaceOrAdd(name: "Connection", value: closeAfter ? "close" : "keep-alive")
        responseHead.headers = nioHeaders

        var buffer = context.channel.allocator.buffer(capacity: body.utf8.count)
        buffer.writeString(body)
        context.write(NIOAny(HTTPServerResponsePart.head(responseHead)), promise: nil)
        context.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
        let writeFuture = context.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil as HTTPHeaders?)))
        guard closeAfter else { return }
        if let onClosed {
            let closePromise = context.eventLoop.makePromise(of: Void.self)
            closePromise.futureResult.whenComplete { _ in onClosed() }
            writeFuture.whenComplete { _ in loopBoundContext.value.close(promise: closePromise) }
        } else {
            writeFuture.whenComplete { _ in loopBoundContext.value.close(promise: nil) }
        }
    }
}
