import Foundation
import Inference
import NIOCore
import NIOHTTP1
import NIOPosix
import LLMServerModels

final class RequestHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private let modelService: any ModelService
    private let mcpService: (any MCPService)?
    private let config: ServerConfig
    private let rateLimiter: RateLimiter?
    private let stateRef: NIOLoopBound<RequestState>

    init(modelService: any ModelService, config: ServerConfig, eventLoop: EventLoop, mcpService: (any MCPService)? = nil, rateLimiter: RateLimiter? = nil) {
        self.modelService = modelService
        self.config = config
        self.mcpService = mcpService
        self.rateLimiter = rateLimiter
        self.stateRef = NIOLoopBound(RequestState(), eventLoop: eventLoop)
    }

    private final class RequestState {
        var requestHead: HTTPRequestHead?
        var requestBodyBuffer: ByteBuffer?
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let part = unwrapInboundIn(data)

        switch part {
        case .head(let head):
            stateRef.value.requestHead = head
            if let lengthStr = head.headers.first(name: "Content-Length"),
               let length = Int(lengthStr), length > 0 {
                stateRef.value.requestBodyBuffer = context.channel.allocator.buffer(capacity: length)
            } else {
                stateRef.value.requestBodyBuffer = context.channel.allocator.buffer(capacity: 0)
            }

        case .body(var buffer):
            if var existing = stateRef.value.requestBodyBuffer {
                existing.writeBuffer(&buffer)
                stateRef.value.requestBodyBuffer = existing
            } else {
                stateRef.value.requestBodyBuffer = buffer
            }

        case .end:
            guard let head = stateRef.value.requestHead else {
                respond(context: context, status: .badRequest, headers: [], body: "Bad Request")
                return
            }

            let corsHeaders = RequestPolicy.corsHeaders(for: head, config: config)

            if head.method == .OPTIONS {
                respond(context: context, status: .noContent, headers: RequestPolicy.corsHeaders(for: head, config: config, isPreflight: true), body: "")
                resetState()
                return
            }

            if let error = RequestPolicy.authError(for: head, config: config, remoteAddress: context.channel.remoteAddress) {
                respond(context: context, status: .unauthorized,
                       headers: corsHeaders + [("Content-Type", "application/json")], body: error)
                resetState()
                return
            }

            let path = Router.normalize(head.uri)
            let route = Router.route(method: head.method, path: path)

            let bodyData: Data? = stateRef.value.requestBodyBuffer.flatMap { buf in
                var copy = buf
                let bytes = copy.readBytes(length: copy.readableBytes) ?? []
                return Data(bytes)
            }

            let loop = context.eventLoop
            let ctxBound = NIOLoopBound(context, eventLoop: loop)
            let rateLimiter = self.rateLimiter
            let modelService = self.modelService
            let mcpService = self.mcpService
            let config = self.config

            Task {
                if let limiter = rateLimiter, await !limiter.allow() {
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: .tooManyRequests,
                                          headers: corsHeaders + [("Content-Type", "application/json")],
                                          body: #"{"error":{"message":"Rate limit exceeded","type":"rate_limit_error"}}"#)
                    }
                    return
                }

                switch route {
                case .head:
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.respond(context: ctx, status: .ok, headers: corsHeaders, body: "")
                    }

                case .health:
                    let body = #"{"status":"healthy","name":"llmserverplus"}"#
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: .ok,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .models:
                    let handler = OpenAIHandler(modelService: modelService)
                    let json = await handler.handleModels()
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: .ok,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: json)
                    }

                case .chatCompletions:
                    let handler = OpenAIHandler(modelService: modelService)
                    let priority = RequestPriority(headerValue: head.headers.first(name: "X-Request-Priority") ?? "normal")
                    let isStreamingRequest = bodyData.flatMap { try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: $0).stream } == true
                    if isStreamingRequest {
                        await handler.handleChatCompletionStream(body: bodyData, priority: priority, context: ctxBound, eventLoop: loop, corsHeaders: corsHeaders)
                        loop.execute { ctxBound.value.close(promise: nil) }
                    } else {
                        let (status, json, extraHeaders) = await handler.handleChatCompletionWithHeaders(body: bodyData, priority: priority)
                        loop.execute {
                            let ctx = ctxBound.value
                            guard ctx.channel.isActive else { return }
                            self.writeResponse(context: ctx, status: status,
                                              headers: corsHeaders + [("Content-Type", "application/json")] + extraHeaders, body: json)
                        }
                    }

                case .anthropicMessages:
                    let handler = AnthropicHandler(modelService: modelService)
                    let isStreamingRequest = bodyData.flatMap { try? JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: $0).stream } == true
                    if isStreamingRequest {
                        await handler.handleMessagesStream(body: bodyData, context: ctxBound, eventLoop: loop, corsHeaders: corsHeaders)
                        loop.execute { ctxBound.value.close(promise: nil) }
                    } else {
                        let (status, json) = await handler.handleMessages(body: bodyData)
                        loop.execute {
                            let ctx = ctxBound.value
                            guard ctx.channel.isActive else { return }
                            self.writeResponse(context: ctx, status: status,
                                              headers: corsHeaders + [("Content-Type", "application/json")], body: json)
                        }
                    }

                case .geminiGenerateContent(let model):
                    let handler = GeminiHandler(modelService: modelService)
                    let (status, json) = await handler.handleGenerateContent(model: model, body: bodyData)
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: json)
                    }

                case .geminiStreamGenerateContent(let model):
                    let handler = GeminiHandler(modelService: modelService)
                    await handler.handleStreamGenerateContent(model: model, body: bodyData, context: ctxBound, eventLoop: loop, corsHeaders: corsHeaders)
                    loop.execute { ctxBound.value.close(promise: nil) }

                case .mcpHealth:
                    let handler = MCPHandler(mcpService: mcpService ?? NullMCPService())
                    let (status, body) = handler.handleHealth()
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .mcpStatus:
                    guard config.mcpEnabled, let mcpService else {
                        loop.execute {
                            let ctx = ctxBound.value
                            guard ctx.channel.isActive else { return }
                            self.writeResponse(context: ctx, status: .notFound, headers: corsHeaders,
                                             body: #"{"error":"MCP disabled"}"#)
                        }
                        return
                    }
                    let mcpStatusHandler = MCPHandler(mcpService: mcpService)
                    let (mcpStatusCode, mcpStatusJson) = await mcpStatusHandler.handleStatus()
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: mcpStatusCode,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: mcpStatusJson)
                    }

                case .mcpTools:
                    guard config.mcpEnabled, let mcpService else {
                        loop.execute {
                            let ctx = ctxBound.value
                            guard ctx.channel.isActive else { return }
                            self.writeResponse(context: ctx, status: .notFound, headers: corsHeaders,
                                             body: #"{"error":"MCP disabled"}"#)
                        }
                        return
                    }
                    let mcpToolsHandler = MCPHandler(mcpService: mcpService)
                    let (mcpToolsCode, mcpToolsJson) = await mcpToolsHandler.handleListTools()
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: mcpToolsCode,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: mcpToolsJson)
                    }

                case .mcpCall:
                    guard config.mcpEnabled, let mcpService else {
                        loop.execute {
                            let ctx = ctxBound.value
                            guard ctx.channel.isActive else { return }
                            self.writeResponse(context: ctx, status: .notFound, headers: corsHeaders,
                                             body: #"{"error":"MCP disabled"}"#)
                        }
                        return
                    }
                    let mcpCallHandler = MCPHandler(mcpService: mcpService)
                    let (mcpCallCode, mcpCallJson) = await mcpCallHandler.handleCallTool(body: bodyData)
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: mcpCallCode,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: mcpCallJson)
                    }

                case .notFound:
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: .notFound, headers: corsHeaders,
                                          body: #"{"error":{"message":"Not found","type":"not_found"}}"#)
                    }
                }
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
        let loopBoundContext = context.loopBound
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
            .whenComplete { _ in loopBoundContext.value.close(promise: nil) }
    }

    private func resetState() {
        stateRef.value.requestHead = nil
        stateRef.value.requestBodyBuffer = nil
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}

private struct NullMCPService: MCPService {
    func startStdioServer() async throws {}
    func stopStdioServer() async {}
    func refreshServers(_ servers: [MCPServerConfig]) async {}
    func status() async throws -> MCPStatusResponse { MCPStatusResponse(servers: []) }
    func listTools() async throws -> MCPToolsResponse { MCPToolsResponse(servers: [], tools: []) }
    func callTool(name: String, arguments: JSONValue?) async throws -> MCPCallResponse {
        throw MCPServiceError.serverNotConnected("disabled")
    }
}
