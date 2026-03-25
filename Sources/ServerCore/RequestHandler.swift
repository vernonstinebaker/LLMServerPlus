import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import LLMServerModels

final class RequestHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private let modelService: any ModelService
    private let config: ServerConfig

    init(modelService: any ModelService, config: ServerConfig) {
        self.modelService = modelService
        self.config = config
    }

    private final class RequestState {
        var requestHead: HTTPRequestHead?
        var requestBodyBuffer: ByteBuffer?
    }

    private var state = RequestState()

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let part = unwrapInboundIn(data)

        switch part {
        case .head(let head):
            state.requestHead = head
            if let lengthStr = head.headers.first(name: "Content-Length"),
               let length = Int(lengthStr), length > 0 {
                state.requestBodyBuffer = context.channel.allocator.buffer(capacity: length)
            }

        case .body(var buffer):
            if var existing = state.requestBodyBuffer {
                existing.writeBuffer(&buffer)
                state.requestBodyBuffer = existing
            } else {
                state.requestBodyBuffer = buffer
            }

        case .end:
            guard let head = state.requestHead else {
                respond(context: context, status: .badRequest, headers: [], body: "Bad Request")
                return
            }

            let corsHeaders = computeCORSHeaders(for: head)

            if head.method == .OPTIONS {
                respond(context: context, status: .noContent, headers: computeCORSHeaders(for: head, isPreflight: true), body: "")
                resetState()
                return
            }

            if let error = checkAuth(head: head, context: context) {
                respond(context: context, status: .unauthorized,
                       headers: corsHeaders + [("Content-Type", "application/json")], body: error)
                resetState()
                return
            }

            let path = Router.normalize(head.uri)
            let route = Router.route(method: head.method, path: path)

            let bodyData: Data? = state.requestBodyBuffer.flatMap { buf in
                var copy = buf
                let bytes = copy.readBytes(length: copy.readableBytes) ?? []
                return Data(bytes)
            }

            let loop = context.eventLoop
            let ctxBound = NIOLoopBound(context, eventLoop: loop)

            switch route {
            case .head:
                respond(context: context, status: .ok, headers: corsHeaders, body: "")

            case .health:
                let body = #"{"status":"healthy","name":"llmserverplus"}"#
                respond(context: context, status: .ok,
                       headers: corsHeaders + [("Content-Type", "application/json")], body: body)

            case .models:
                let handler = OpenAIHandler(modelService: modelService)
                Task {
                    let json = await handler.handleModels()
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: .ok,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: json)
                    }
                }

            case .chatCompletions:
                let handler = OpenAIHandler(modelService: modelService)
                if head.headers.first(name: "Accept")?.contains("text/event-stream") ?? false {
                    Task {
                        await handler.handleChatCompletionStream(body: bodyData, context: ctxBound.value, corsHeaders: corsHeaders)
                        loop.execute { ctxBound.value.close(promise: nil) }
                    }
                } else {
                    Task {
                        let (status, json) = await handler.handleChatCompletion(body: bodyData)
                        loop.execute {
                            let ctx = ctxBound.value
                            guard ctx.channel.isActive else { return }
                            self.writeResponse(context: ctx, status: status,
                                              headers: corsHeaders + [("Content-Type", "application/json")], body: json)
                        }
                    }
                }

            case .anthropicMessages:
                let handler = AnthropicHandler(modelService: modelService)
                if head.headers.first(name: "Accept")?.contains("text/event-stream") ?? false {
                    Task {
                        await handler.handleMessagesStream(body: bodyData, context: ctxBound.value, corsHeaders: corsHeaders)
                        loop.execute { ctxBound.value.close(promise: nil) }
                    }
                } else {
                    Task {
                        let (status, json) = await handler.handleMessages(body: bodyData)
                        loop.execute {
                            let ctx = ctxBound.value
                            guard ctx.channel.isActive else { return }
                            self.writeResponse(context: ctx, status: status,
                                              headers: corsHeaders + [("Content-Type", "application/json")], body: json)
                        }
                    }
                }

            case .notFound:
                respond(context: context, status: .notFound, headers: corsHeaders,
                       body: #"{"error":{"message":"Not found","type":"not_found"}}"#)
            }

            resetState()
        }
    }

    // MARK: - Response Writing

    private func respond(
        context: ChannelHandlerContext,
        status: HTTPResponseStatus,
        headers: [(String, String)],
        body: String
    ) {
        guard context.channel.isActive else { return }
        writeResponse(context: context, status: status, headers: headers, body: body)
    }

    private func writeResponse(
        context: ChannelHandlerContext,
        version: HTTPVersion = .http1_1,
        status: HTTPResponseStatus,
        headers: [(String, String)],
        body: String
    ) {
        var responseHead = HTTPResponseHead(version: version, status: status)
        var nioHeaders = HTTPHeaders()
        for (name, value) in headers { nioHeaders.add(name: name, value: value) }
        nioHeaders.add(name: "Content-Length", value: String(body.utf8.count))
        nioHeaders.add(name: "Connection", value: "close")
        responseHead.headers = nioHeaders

        var buffer = context.channel.allocator.buffer(capacity: body.utf8.count)
        buffer.writeString(body)

        context.write(NIOAny(HTTPServerResponsePart.head(responseHead)), promise: nil)
        context.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
        context.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil as HTTPHeaders?)))
            .whenComplete { _ in context.close(promise: nil) }
    }

    // MARK: - CORS

    private func computeCORSHeaders(for head: HTTPRequestHead, isPreflight: Bool = false) -> [(String, String)] {
        guard !config.allowedOrigins.isEmpty else { return [] }
        let origin = head.headers.first(name: "Origin")
        var headers: [(String, String)] = []

        if config.allowedOrigins.contains("*") {
            headers.append(("Access-Control-Allow-Origin", "*"))
        } else if let origin, config.allowedOrigins.contains(origin) {
            headers.append(("Access-Control-Allow-Origin", origin))
            headers.append(("Vary", "Origin"))
        } else if origin != nil { return [] }

        if isPreflight {
            let reqMethod = head.headers.first(name: "Access-Control-Request-Method")
            headers.append(("Access-Control-Allow-Methods", reqMethod ?? "GET, POST, OPTIONS, HEAD"))
            let reqHeaders = head.headers.first(name: "Access-Control-Request-Headers")
            headers.append(("Access-Control-Allow-Headers", reqHeaders ?? "Content-Type, Authorization"))
            headers.append(("Access-Control-Max-Age", "600"))
        }
        return headers
    }

    // MARK: - Auth

    private func checkAuth(head: HTTPRequestHead, context: ChannelHandlerContext) -> String? {
        guard let authToken = config.authToken else { return nil }
        let publicPaths: Set<String> = ["/", "/health"]
        let path = Router.normalize(head.uri)
        guard !publicPaths.contains(path) else { return nil }

        if config.trustLoopback, let addr = context.channel.remoteAddress {
            let desc = addr.description
            if desc.contains("127.0.0.1") || desc.contains("::1") { return nil }
        }

        let authHeader = head.headers.first(name: "Authorization") ?? ""
        let token = authHeader.hasPrefix("Bearer ") ? String(authHeader.dropFirst(7)) : ""
        if token != authToken {
            return #"{"error":{"message":"Invalid access key","type":"authentication_error"}}"#
        }
        return nil
    }

    private func resetState() {
        state = RequestState()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}
