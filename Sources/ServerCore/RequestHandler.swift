import Foundation
import Inference
import NIOCore
import NIOHTTP1
import LLMServerModels

final class RequestHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private let modelService: any ModelService
    private let mcpService: (any MCPService)?
    private let config: ServerConfig
    private let rateLimiter: RateLimiter?
    private let logStore: RequestLogStore?
    private let stateRef: NIOLoopBound<RequestState>
    private let configMutator: (@Sendable (ServerConfig) async throws -> ServerConfig)?
    private let shutdownHandler: (@Sendable () async -> Void)?
    private let localModelLister: (@Sendable () async -> [ModelInfo])?
    private let remoteModelLister: (@Sendable () async -> [ModelInfo])?

    init(
        modelService: any ModelService,
        config: ServerConfig,
        eventLoop: EventLoop,
        mcpService: (any MCPService)? = nil,
        rateLimiter: RateLimiter? = nil,
        logStore: RequestLogStore? = nil,
        configMutator: (@Sendable (ServerConfig) async throws -> ServerConfig)? = nil,
        shutdownHandler: (@Sendable () async -> Void)? = nil,
        localModelLister: (@Sendable () async -> [ModelInfo])? = nil,
        remoteModelLister: (@Sendable () async -> [ModelInfo])? = nil
    ) {
        self.modelService = modelService
        self.mcpService = mcpService
        self.rateLimiter = rateLimiter
        self.logStore = logStore
        self.stateRef = NIOLoopBound(RequestState(), eventLoop: eventLoop)
        self.configMutator = configMutator
        self.shutdownHandler = shutdownHandler
        self.localModelLister = localModelLister
        self.remoteModelLister = remoteModelLister
        self.config = config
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
            let logStore = self.logStore
            let requestStart = Date()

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

                var responseStatus = HTTPResponseStatus.ok
                var inferenceModel: String? = nil
                var inferencePromptTokens: Int? = nil
                var inferenceCompletionTokens: Int? = nil
                var inferenceTokensPerSecond: Double? = nil
                var inferenceFinishReason: String? = nil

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
                    let chatRequest = bodyData.flatMap { try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: $0) }
                    let isStreamingRequest = chatRequest?.stream == true
                    if isStreamingRequest {
                        inferenceModel = chatRequest?.model
                        await handler.handleChatCompletionStream(body: bodyData, priority: priority, context: ctxBound, eventLoop: loop, corsHeaders: corsHeaders)
                        loop.execute { ctxBound.value.close(promise: nil) }
                    } else {
                        let (status, json, extraHeaders) = await handler.handleChatCompletionWithHeaders(body: bodyData, priority: priority)
                        responseStatus = status
                        if let data = json.data(using: .utf8),
                           let resp = try? JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: data) {
                            inferenceModel = resp.model
                            inferencePromptTokens = resp.usage?.promptTokens
                            inferenceCompletionTokens = resp.usage?.completionTokens
                            inferenceFinishReason = resp.choices.first?.finishReason
                            if let ct = resp.usage?.completionTokens, ct > 0 {
                                let durationSec = Date().timeIntervalSince(requestStart)
                                if durationSec > 0 {
                                    inferenceTokensPerSecond = Double(ct) / durationSec
                                }
                            }
                        }
                        loop.execute {
                            let ctx = ctxBound.value
                            guard ctx.channel.isActive else { return }
                            self.writeResponse(context: ctx, status: status,
                                              headers: corsHeaders + [("Content-Type", "application/json")] + extraHeaders, body: json)
                        }
                    }

                case .anthropicMessages:
                    let handler = AnthropicHandler(modelService: modelService)
                    let anthropicRequest = bodyData.flatMap { try? JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: $0) }
                    let isStreamingRequest = anthropicRequest?.stream == true
                    if isStreamingRequest {
                        inferenceModel = anthropicRequest?.model
                        await handler.handleMessagesStream(body: bodyData, context: ctxBound, eventLoop: loop, corsHeaders: corsHeaders)
                        loop.execute { ctxBound.value.close(promise: nil) }
                    } else {
                        let (status, json) = await handler.handleMessages(body: bodyData)
                        responseStatus = status
                        if let data = json.data(using: .utf8),
                           let resp = try? JSONCoding.decode(AnthropicModels.MessagesResponse.self, from: data) {
                            inferenceModel = resp.model
                            inferencePromptTokens = resp.usage.inputTokens
                            inferenceCompletionTokens = resp.usage.outputTokens
                            inferenceFinishReason = resp.stopReason
                            let ct = resp.usage.outputTokens
                            if ct > 0 {
                                let durationSec = Date().timeIntervalSince(requestStart)
                                if durationSec > 0 {
                                    inferenceTokensPerSecond = Double(ct) / durationSec
                                }
                            }
                        }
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
                    responseStatus = status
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

                case .mcpStatus, .mcpTools, .mcpCall:
                    await handleEnabledMCPRoute(route, config: config, mcpService: mcpService, bodyData: bodyData, ctxBound: ctxBound, loop: loop, corsHeaders: corsHeaders)

                case .log:
                    let entries = await logStore?.allEntries() ?? []
                    let response = RequestLogResponse(entries: entries)
                    let json = (try? String(data: JSONCoding.encode(response), encoding: .utf8)) ?? #"{"entries":[]}"#
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: .ok,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: json)
                    }

                case .logClear:
                    await logStore?.clear()
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: .ok,
                                          headers: corsHeaders + [("Content-Type", "application/json")],
                                          body: #"{"cleared":true}"#)
                    }

                case .v1Shutdown:
                    let lifecycleHandler = LifecycleHandler(
                        shutdown: self.shutdownHandler ?? {},
                        reload: { c in c }
                    )
                    let (status, body) = await lifecycleHandler.handleShutdown()
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1Reload:
                    let mutator = self.configMutator
                    let lifecycleHandler = LifecycleHandler(
                        shutdown: {},
                        reload: { c in
                            if let m = mutator { return (try? await m(c)) ?? c }
                            return c
                        }
                    )
                    let (status, body) = await lifecycleHandler.handleReload(currentConfig: config)
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1SettingsGet:
                    let settingsHandler = SettingsHandler(
                        currentConfig: { config },
                        mutate: self.configMutator ?? { c in c }
                    )
                    let (status, body) = await settingsHandler.handleGet()
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1SettingsPut:
                    let settingsHandler = SettingsHandler(
                        currentConfig: { config },
                        mutate: self.configMutator ?? { c in c }
                    )
                    let (status, body) = await settingsHandler.handlePut(body: bodyData)
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1SettingsPatch:
                    let settingsHandler = SettingsHandler(
                        currentConfig: { config },
                        mutate: self.configMutator ?? { c in c }
                    )
                    let (status, body) = await settingsHandler.handlePatch(body: bodyData)
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1ProvidersGet:
                    let providersHandler = ProvidersHandler(
                        currentConfig: { config },
                        mutate: self.configMutator ?? { c in c }
                    )
                    let (status, body) = await providersHandler.handleGet()
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1ProvidersUpsert:
                    let providersHandler = ProvidersHandler(
                        currentConfig: { config },
                        mutate: self.configMutator ?? { c in c }
                    )
                    let (status, body) = await providersHandler.handleUpsert(body: bodyData)
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1ProvidersDelete(let name):
                    let providersHandler = ProvidersHandler(
                        currentConfig: { config },
                        mutate: self.configMutator ?? { c in c }
                    )
                    let (status, body) = await providersHandler.handleDelete(name: name)
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1ProvidersHealth:
                    let providersHandler = ProvidersHandler(
                        currentConfig: { config },
                        mutate: self.configMutator ?? { c in c }
                    )
                    let (status, body) = await providersHandler.handleAllHealth()
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1ProviderHealth(let name):
                    let providersHandler = ProvidersHandler(
                        currentConfig: { config },
                        mutate: self.configMutator ?? { c in c }
                    )
                    let (status, body) = await providersHandler.handleHealth(name: name)
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1ModelsHealth:
                    let modelsHandler = ModelsHealthHandler(modelsDirectory: config.modelsDirectory)
                    let (status, body) = await modelsHandler.handleHealth()
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1ModelsLocalGet, .v1ModelsLocalHealth, .v1ModelsRemoteGet, .v1ModelsRemoteHealth:
                    let localLister: @Sendable () async -> [ModelInfo] = self.localModelLister ?? { await modelService.listModels() }
                    let remoteLister: @Sendable () async -> [ModelInfo] = self.remoteModelLister ?? { [] }
                    let modelsHandler = ModelsHandler(
                        localLister: localLister,
                        remoteLister: remoteLister,
                        modelsDirectory: config.modelsDirectory
                    )
                    let (status, body): (HTTPResponseStatus, String)
                    switch route {
                    case .v1ModelsLocalGet:    (status, body) = await modelsHandler.handleGetLocal()
                    case .v1ModelsLocalHealth: (status, body) = await modelsHandler.handleLocalHealth()
                    case .v1ModelsRemoteGet:   (status, body) = await modelsHandler.handleGetRemote()
                    default:                   (status, body) = await modelsHandler.handleRemoteHealth()
                    }
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1MCPServersGet:
                    let mcpServersHandler = MCPServersHandler(
                        currentConfig: { config },
                        mutate: self.configMutator ?? { c in c },
                        mcpService: mcpService
                    )
                    let (status, body) = await mcpServersHandler.handleGet()
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1MCPServersUpsert:
                    let mcpServersHandler = MCPServersHandler(
                        currentConfig: { config },
                        mutate: self.configMutator ?? { c in c },
                        mcpService: mcpService
                    )
                    let (status, body) = await mcpServersHandler.handleUpsert(body: bodyData)
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1MCPServersDelete(let name):
                    let mcpServersHandler = MCPServersHandler(
                        currentConfig: { config },
                        mutate: self.configMutator ?? { c in c },
                        mcpService: mcpService
                    )
                    let (status, body) = await mcpServersHandler.handleDelete(name: name)
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1MCPHealthGet:
                    let handler = MCPHandler(mcpService: mcpService ?? NullMCPService())
                    let (status, body) = handler.handleHealth()
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .v1MCPServerHealth(let name):
                    let mcpServersHandler = MCPServersHandler(
                        currentConfig: { config },
                        mutate: self.configMutator ?? { c in c },
                        mcpService: mcpService
                    )
                    let (status, body) = await mcpServersHandler.handleServerHealth(name: name)
                    responseStatus = status
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: status,
                                          headers: corsHeaders + [("Content-Type", "application/json")], body: body)
                    }

                case .notFound:
                    responseStatus = .notFound
                    loop.execute {
                        let ctx = ctxBound.value
                        guard ctx.channel.isActive else { return }
                        self.writeResponse(context: ctx, status: .notFound, headers: corsHeaders,
                                          body: #"{"error":{"message":"Not found","type":"not_found"}}"#)
                    }
                }

                let shouldLog: Bool
                switch route {
                case .health, .head, .mcpHealth, .mcpStatus, .log, .logClear: shouldLog = false
                default: shouldLog = true
                }

                if shouldLog, let store = logStore {
                    let duration = Date().timeIntervalSince(requestStart) * 1000
                    let entry = RequestLogEntry(
                        method: head.method.rawValue,
                        path: path,
                        statusCode: Int(responseStatus.code),
                        durationMs: duration,
                        model: inferenceModel,
                        promptTokens: inferencePromptTokens,
                        completionTokens: inferenceCompletionTokens,
                        tokensPerSecond: inferenceTokensPerSecond,
                        finishReason: inferenceFinishReason
                    )
                    await store.append(entry)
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

    private func handleEnabledMCPRoute(
        _ route: Router.Route,
        config: ServerConfig,
        mcpService: (any MCPService)?,
        bodyData: Data?,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        corsHeaders: [(String, String)]
    ) async {
        guard config.mcpEnabled, let mcpService else {
            loop.execute {
                let ctx = ctxBound.value
                guard ctx.channel.isActive else { return }
                self.writeResponse(context: ctx, status: .notFound, headers: corsHeaders,
                                   body: #"{"error":"MCP disabled"}"#)
            }
            return
        }
        let handler = MCPHandler(mcpService: mcpService)
        let (code, json): (HTTPResponseStatus, String)
        switch route {
        case .mcpStatus: (code, json) = await handler.handleStatus()
        case .mcpTools:  (code, json) = await handler.handleListTools()
        case .mcpCall:   (code, json) = await handler.handleCallTool(body: bodyData)
        default: return
        }
        loop.execute {
            let ctx = ctxBound.value
            guard ctx.channel.isActive else { return }
            self.writeResponse(context: ctx, status: code,
                               headers: corsHeaders + [("Content-Type", "application/json")], body: json)
        }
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
    func listToolsForServer(_ name: String) async throws -> MCPServerSummary {
        throw MCPServiceError.invalidConfiguration("MCP disabled")
    }
    func callTool(name: String, arguments: JSONValue?) async throws -> MCPCallResponse {
        throw MCPServiceError.serverNotConnected("disabled")
    }
}
