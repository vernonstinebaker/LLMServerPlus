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
    private let stateRef: NIOLoopBound<RequestState>

    init(modelService: any ModelService, config: ServerConfig, eventLoop: EventLoop, mcpService: (any MCPService)? = nil) {
        self.modelService = modelService
        self.config = config
        self.mcpService = mcpService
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
                let isStreamingRequest = bodyData.flatMap { try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: $0).stream } == true
                if isStreamingRequest {
                    Task {
                        await handler.handleChatCompletionStream(body: bodyData, context: ctxBound, eventLoop: loop, corsHeaders: corsHeaders)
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
                let isStreamingRequest = bodyData.flatMap { try? JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: $0).stream } == true
                if isStreamingRequest {
                    Task {
                        await handler.handleMessagesStream(body: bodyData, context: ctxBound, eventLoop: loop, corsHeaders: corsHeaders)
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

            case .mcpHealth:
                let handler = MCPHandler(mcpService: mcpService ?? NullMCPService())
                let (status, body) = handler.handleHealth()
                respond(context: context, status: status,
                       headers: corsHeaders + [("Content-Type", "application/json")], body: body)

            case .mcpStatus:
                guard config.mcpEnabled, let mcpService else {
                    respond(context: context, status: .notFound, headers: corsHeaders,
                           body: #"{"error":"MCP disabled"}"#)
                    break
                }
                let handler = MCPHandler(mcpService: mcpService)
                Task {
                    let (status, json) = await handler.handleStatus()
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: json)
                    }
                }

            case .mcpTools:
                guard config.mcpEnabled, let mcpService else {
                    respond(context: context, status: .notFound, headers: corsHeaders,
                           body: #"{"error":"MCP disabled"}"#)
                    break
                }
                let handler = MCPHandler(mcpService: mcpService)
                Task {
                    let (status, json) = await handler.handleListTools()
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: json)
                    }
                }

            case .mcpCall:
                guard config.mcpEnabled, let mcpService else {
                    respond(context: context, status: .notFound, headers: corsHeaders,
                           body: #"{"error":"MCP disabled"}"#)
                    break
                }
                let handler = MCPHandler(mcpService: mcpService)
                Task {
                    let (status, json) = await handler.handleCallTool(body: bodyData)
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: json)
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
