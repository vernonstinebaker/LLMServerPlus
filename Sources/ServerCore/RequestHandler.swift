import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1

final class RequestHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private let config: ServerConfig
    private let currentConfig: @Sendable () -> ServerConfig
    private let maxBodySizeBytes: Int
    private let logStore: RequestLogStore?
    private let inferenceLogStore: RequestLogStore?
    private let stateRef: NIOLoopBound<RequestState>

    private let openAIHandler: OpenAIHandler
    private let anthropicHandler: AnthropicHandler
    private let geminiHandler: GeminiHandler
    private let mcpHandler: MCPHandler
    private let lifecycleHandler: LifecycleHandler
    private let processTerminator: (@Sendable () -> Void)?
    private let settingsHandler: SettingsHandler
    private let providersHandler: ProvidersHandler
    private let modelsHandler: ModelsHandler
    private let mcpServersHandler: MCPServersHandler
    private let diagnosticsHandler: DiagnosticsHandler
    private let mcpServiceProvider: @Sendable () -> (any MCPService)?

    init(
        modelService: any ModelService,
        config: ServerConfig,
        eventLoop: EventLoop,
        mcpService: (any MCPService)? = nil,
        logStore: RequestLogStore? = nil,
        inferenceLogStore: RequestLogStore? = nil,
        configMutator: (@Sendable (ServerConfig) async throws -> ServerConfig)? = nil,
        shutdownHandler: (@Sendable () async -> Void)? = nil,
        reloadHandler: (@Sendable () async throws -> Void)? = nil,
        processTerminator: (@Sendable () -> Void)? = nil,
        localModelLister: (@Sendable () async -> [ModelInfo])? = nil,
        diagnosticModelLister: (@Sendable () async -> [ModelInfo])? = nil,
        remoteModelLister: (@Sendable () async -> [ModelInfo])? = nil,
        remoteProviderLister: (@Sendable (String) async -> [ModelInfo])? = nil,
        remoteModelCounter: (@Sendable () async -> Int)? = nil,
        configProvider: (@Sendable () -> ServerConfig)? = nil,
        diskLoader: (@Sendable () -> ServerConfig?)? = nil,
        mcpServiceProvider: (@Sendable () -> (any MCPService)?)? = nil
    ) {
        self.config = config
        maxBodySizeBytes = config.maxBodySizeBytes
        self.logStore = logStore
        self.inferenceLogStore = inferenceLogStore
        let capturedMCP = mcpService
        let getMCP: @Sendable () -> (any MCPService)? = mcpServiceProvider ?? { capturedMCP }
        self.mcpServiceProvider = getMCP
        stateRef = NIOLoopBound(RequestState(), eventLoop: eventLoop)

        let throwingMutator: @Sendable (ServerConfig) async throws -> ServerConfig = configMutator ?? { c in c }
        let diskReloader: @Sendable () async throws -> Void = reloadHandler ?? {}
        let getConfig: @Sendable () -> ServerConfig = configProvider ?? { config }
        currentConfig = getConfig

        openAIHandler = OpenAIHandler(modelService: modelService, localModelLister: localModelLister)
        anthropicHandler = AnthropicHandler(modelService: modelService)
        geminiHandler = GeminiHandler(modelService: modelService)
        mcpHandler = MCPHandler(mcpService: { getMCP() ?? NullMCPService() })

        lifecycleHandler = LifecycleHandler(shutdown: shutdownHandler ?? {}, reload: diskReloader)
        self.processTerminator = processTerminator
        settingsHandler = SettingsHandler(currentConfig: getConfig, mutate: throwingMutator, diskLoader: diskLoader)
        providersHandler = ProvidersHandler(currentConfig: getConfig, mutate: throwingMutator)

        let localLister: @Sendable () async -> [ModelInfo] = localModelLister ?? { await modelService.listModels() }
        let diagnosticLister: @Sendable () async -> [ModelInfo] = diagnosticModelLister ?? localLister
        let remoteLister: @Sendable () async -> [ModelInfo] = remoteModelLister ?? { [] }
        let remoteProviderListerClosure: @Sendable (String) async -> [ModelInfo] = remoteProviderLister ?? { _ in [] }
        let remoteCounter: @Sendable () async -> Int = remoteModelCounter ?? { await remoteLister().count }
        modelsHandler = ModelsHandler(
            localLister: localLister,
            remoteLister: remoteLister,
            modelsDirectory: config.modelsDirectory,
            remoteProviderLister: remoteProviderListerClosure,
            modelCounter: { ModelDiscovery().countModels(at: config.modelsDirectory) },
            remoteModelCounter: remoteCounter,
            unloadCachedModels: { try await modelService.unloadCachedModels() }
        )

        mcpServersHandler = MCPServersHandler(
            currentConfig: getConfig,
            mutate: throwingMutator,
            mcpService: mcpService,
            mcpServiceProvider: getMCP
        )
        diagnosticsHandler = DiagnosticsHandler(
            statsProvider: { await modelService.prefixCacheStats() },
            runtimeProvider: { await modelService.localRuntimeDiagnostics() },
            distributedProvider: { await modelService.distributedInferenceDiagnostics() },
            modelsProvider: {
                async let models = diagnosticLister()
                async let runtime = modelService.localRuntimeDiagnostics()
                return await ModelsDiagnostics(models: models, activeModelID: runtime.activeModelID)
            },
            memoryProvider: { await modelService.localMemoryDiagnostics() },
            benchmarksProvider: { await modelService.latestBenchmarkDiagnostics() }
        )
    }

    private struct QueuedRequest {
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
    }

    private final class RequestState {
        var requestHead: HTTPRequestHead?
        var requestBodyBuffer: ByteBuffer?
        var runningTask: Task<Void, Never>?
        var pending: [QueuedRequest] = []
        var channelCancelled = false
        var rejected = false
    }

    private static func logPageRequest(from uri: String) -> (limit: Int, cursor: String?)? {
        guard let components = URLComponents(string: "http://localhost\(uri)") else { return nil }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value {
                query[item.name] = value
            }
        }
        let limit: Int
        if let rawLimit = query["limit"] {
            guard let parsedLimit = Int(rawLimit), (1 ... RequestLogStore.maximumPageSize).contains(parsedLimit) else {
                return nil
            }
            limit = parsedLimit
        } else {
            limit = RequestLogStore.defaultPageSize
        }
        return (limit: limit, cursor: query["cursor"])
    }

    private func handleHead(_ head: HTTPRequestHead, context: ChannelHandlerContext) {
        stateRef.value.requestHead = head
        stateRef.value.rejected = false
        if
            let lengthStr = head.headers.first(name: "Content-Length"),
            let length = Int(lengthStr), length > 0
        {
            guard length <= maxBodySizeBytes else {
                stateRef.value.rejected = true
                respond(
                    context: context,
                    status: .payloadTooLarge,
                    headers: [],
                    body: "Payload Too Large",
                    closeAfter: true
                )
                context.close(promise: nil)
                return
            }
            stateRef.value.requestBodyBuffer = context.channel.allocator.buffer(capacity: length)
        } else {
            stateRef.value.requestBodyBuffer = context.channel.allocator.buffer(capacity: 0)
        }
    }

    private func handleBody(_ buffer: inout ByteBuffer, context: ChannelHandlerContext) {
        guard !stateRef.value.rejected else { return }
        if var existing = stateRef.value.requestBodyBuffer {
            guard existing.writerIndex + buffer.readableBytes <= maxBodySizeBytes else {
                stateRef.value.rejected = true
                respond(
                    context: context,
                    status: .payloadTooLarge,
                    headers: [],
                    body: "Payload Too Large",
                    closeAfter: true
                )
                context.close(promise: nil)
                return
            }
            existing.writeBuffer(&buffer)
            stateRef.value.requestBodyBuffer = existing
        } else {
            guard buffer.readableBytes <= maxBodySizeBytes else {
                stateRef.value.rejected = true
                respond(
                    context: context,
                    status: .payloadTooLarge,
                    headers: [],
                    body: "Payload Too Large",
                    closeAfter: true
                )
                context.close(promise: nil)
                return
            }
            stateRef.value.requestBodyBuffer = buffer
        }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let part = unwrapInboundIn(data)

        switch part {
        case let .head(head):
            handleHead(head, context: context)

        case var .body(buffer):
            handleBody(&buffer, context: context)

        case .end:
            guard !stateRef.value.rejected else { return }
            guard let head = stateRef.value.requestHead else {
                respond(context: context, status: .badRequest, headers: [], body: "Bad Request", closeAfter: true)
                return
            }

            let corsHeaders = RequestPolicy.corsHeaders(for: head, config: config)
            let closeAfter = HTTPConnectionPolicy.shouldClose(
                version: head.version,
                requestConnectionHeader: head.headers.first(name: "connection")
            )

            if head.method == .OPTIONS {
                respond(
                    context: context,
                    status: .noContent,
                    headers: RequestPolicy.corsHeaders(for: head, config: config, isPreflight: true),
                    body: "",
                    closeAfter: closeAfter
                )
                resetParseState()
                return
            }

            if
                let error = RequestPolicy.authError(
                    for: head,
                    config: config,
                    remoteAddress: context.channel.remoteAddress
                )
            {
                respond(
                    context: context,
                    status: .unauthorized,
                    headers: corsHeaders,
                    body: error,
                    isJSON: true,
                    closeAfter: closeAfter
                )
                resetParseState()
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
            let queued = QueuedRequest(
                head: head,
                bodyData: bodyData,
                corsHeaders: corsHeaders,
                path: path,
                route: route,
                closeAfter: closeAfter,
                requestStart: Date(),
                peerAddress: context.channel.remoteAddress?.description,
                ctxBound: NIOLoopBound(context, eventLoop: loop),
                loop: loop
            )
            resetParseState()
            stateRef.value.pending.append(queued)
            startNextQueuedRequest()
        }
    }

    private struct LogContext {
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
        var stream: Bool?
        var rejectedToolCalls: Int?
        var shouldLog: Bool = true
        var isInference: Bool = false
    }

    private func startNextQueuedRequest() {
        let state = stateRef.value
        guard !state.channelCancelled, state.runningTask == nil, !state.pending.isEmpty else { return }
        let work = state.pending.removeFirst()
        guard work.ctxBound.value.channel.isActive else {
            state.pending.removeAll()
            return
        }
        let route = work.route
        let head = work.head
        let bodyData = work.bodyData
        let ctxBound = work.ctxBound
        let loop = work.loop
        let corsHeaders = work.corsHeaders
        let closeAfter = work.closeAfter
        let path = work.path
        let requestStart = work.requestStart
        let method = head.method.rawValue
        let peerAddress = work.peerAddress
        let task = Task {
            var logContext = await self.dispatchRoute(
                route: route,
                head: head,
                bodyData: bodyData,
                ctxBound: ctxBound,
                loop: loop,
                corsHeaders: corsHeaders,
                closeAfter: closeAfter
            )

            logContext.peerAddress = peerAddress
            if let store = self.logStore, logContext.shouldLog {
                let entry = RequestLogEntry(
                    method: method,
                    path: path,
                    statusCode: Int(logContext.status.code),
                    durationMs: Date().timeIntervalSince(requestStart) * 1000,
                    model: logContext.model,
                    promptTokens: logContext.promptTokens,
                    completionTokens: logContext.completionTokens,
                    tokensPerSecond: logContext.tokensPerSecond,
                    finishReason: logContext.finishReason,
                    queueWaitMs: logContext.queueWaitMs,
                    peerAddress: logContext.peerAddress,
                    userAgent: logContext.userAgent,
                    bodyBytes: logContext.bodyBytes,
                    stream: logContext.stream,
                    rejectedToolCalls: logContext.rejectedToolCalls
                )
                await store.append(entry)
                if let inferenceStore = self.inferenceLogStore, logContext.isInference {
                    await inferenceStore.append(entry)
                }
            }

            loop.execute {
                self.stateRef.value.runningTask = nil
                self.startNextQueuedRequest()
            }
        }
        stateRef.value.runningTask = task
    }

    private func dispatchRoute(
        route: Router.Route,
        head: HTTPRequestHead,
        bodyData: Data?,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        corsHeaders: [(String, String)],
        closeAfter: Bool
    ) async -> LogContext {
        var log = LogContext()
        let requestStart = Date()
        log.userAgent = head.headers.first(name: "User-Agent")
        log.bodyBytes = bodyData?.count

        if
            await handleSystemRoutes(
                route,
                head: head,
                ctxBound: ctxBound,
                loop: loop,
                cors: corsHeaders,
                closeAfter: closeAfter,
                log: &log
            )
        {
            return log
        }
        if
            await handleChatRoutes(
                route,
                head: head,
                bodyData: bodyData,
                ctxBound: ctxBound,
                loop: loop,
                cors: corsHeaders,
                closeAfter: closeAfter,
                log: &log,
                requestStart: requestStart
            )
        {
            return log
        }
        if
            await handleSettingsRoutes(
                route,
                bodyData: bodyData,
                ctxBound: ctxBound,
                loop: loop,
                cors: corsHeaders,
                closeAfter: closeAfter,
                log: &log
            )
        {
            return log
        }
        if
            await handleProviderRoutes(
                route,
                bodyData: bodyData,
                ctxBound: ctxBound,
                loop: loop,
                cors: corsHeaders,
                closeAfter: closeAfter,
                log: &log
            )
        {
            return log
        }
        if
            await handleModelsRoutes(
                route,
                ctxBound: ctxBound,
                loop: loop,
                cors: corsHeaders,
                closeAfter: closeAfter,
                log: &log
            )
        {
            return log
        }
        if
            await handleMCPRoutes(
                route,
                head: head,
                bodyData: bodyData,
                ctxBound: ctxBound,
                loop: loop,
                cors: corsHeaders,
                closeAfter: closeAfter,
                log: &log
            )
        {
            return log
        }

        log.status = .notFound
        loop.execute {
            let ctx = ctxBound.value
            guard ctx.channel.isActive else { return }
            self.writeResponse(
                context: ctx,
                status: .notFound,
                headers: corsHeaders,
                body: #"{"error":{"message":"Not found","type":"not_found"}}"#,
                isJSON: true,
                closeAfter: closeAfter
            )
        }
        return log
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func handleSystemRoutes(
        _ route: Router.Route,
        head: HTTPRequestHead,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        cors: [(String, String)],
        closeAfter: Bool,
        log: inout LogContext
    ) async -> Bool {
        switch route {
        case .head:
            log.shouldLog = false
            loop.execute {
                let ctx = ctxBound.value
                guard ctx.channel.isActive else { return }
                self.respond(context: ctx, status: .ok, headers: cors, body: "", closeAfter: closeAfter)
            }
            return true
        case .health:
            log.shouldLog = false
            sendJSON(
                status: .ok,
                body: #"{"status":"healthy","name":"llmserverplus"}"#,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .log:
            log.shouldLog = false
            guard let query = Self.logPageRequest(from: head.uri) else {
                sendJSON(
                    status: .badRequest,
                    body: #"{"error":"Invalid log pagination query"}"#,
                    corsHeaders: cors,
                    loop: loop,
                    ctxBound: ctxBound,
                    closeAfter: closeAfter
                )
                return true
            }
            let response = await logStore?
                .page(limit: query.limit, before: query.cursor) ?? RequestLogResponse(entries: [])
            let json: String = if
                let data = try? JSONCoding.encode(response),
                let string = String(data: data, encoding: .utf8)
            {
                string
            } else {
                #"{"error":"Failed to encode log entries","entries":[]}"#
            }
            sendJSON(status: .ok, body: json, corsHeaders: cors, loop: loop, ctxBound: ctxBound, closeAfter: closeAfter)
            return true
        case .logClear:
            log.shouldLog = false
            await logStore?.clear()
            sendJSON(
                status: .ok,
                body: #"{"cleared":true}"#,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .inferenceLog:
            log.shouldLog = false
            guard let query = Self.logPageRequest(from: head.uri) else {
                sendJSON(
                    status: .badRequest,
                    body: #"{"error":"Invalid log pagination query"}"#,
                    corsHeaders: cors,
                    loop: loop,
                    ctxBound: ctxBound,
                    closeAfter: closeAfter
                )
                return true
            }
            let response = await inferenceLogStore?
                .page(limit: query.limit, before: query.cursor) ?? RequestLogResponse(entries: [])
            let json: String = if
                let data = try? JSONCoding.encode(response),
                let string = String(data: data, encoding: .utf8)
            {
                string
            } else {
                #"{"error":"Failed to encode log entries","entries":[]}"#
            }
            sendJSON(status: .ok, body: json, corsHeaders: cors, loop: loop, ctxBound: ctxBound, closeAfter: closeAfter)
            return true
        case .inferenceLogClear:
            log.shouldLog = false
            await inferenceLogStore?.clear()
            sendJSON(
                status: .ok,
                body: #"{"cleared":true}"#,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1Shutdown:
            let (status, body) = await lifecycleHandler.handleShutdown()
            log.status = status
            sendShutdownResponse(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound
            )
            return true
        case .v1Reload:
            let (status, body) = await lifecycleHandler.handleReload()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1QueueStatus:
            log.shouldLog = false
            let json = await openAIHandler.handleQueueStatus()
            sendJSON(status: .ok, body: json, corsHeaders: cors, loop: loop, ctxBound: ctxBound, closeAfter: closeAfter)
            return true
        case .v1DiagnosticsCache:
            log.shouldLog = false
            let (status, body) = await diagnosticsHandler.handleCacheStats()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1DiagnosticsRuntime:
            log.shouldLog = false
            let (status, body) = await diagnosticsHandler.handleRuntimeDiagnostics()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1DiagnosticsDistributed:
            log.shouldLog = false
            let (status, body) = await diagnosticsHandler.handleDistributedDiagnostics()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1DiagnosticsModels:
            log.shouldLog = false
            let (status, body) = await diagnosticsHandler.handleModelsDiagnostics()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1DiagnosticsMemory:
            log.shouldLog = false
            let (status, body) = await diagnosticsHandler.handleMemoryDiagnostics()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1DiagnosticsBenchmarks:
            log.shouldLog = false
            let (status, body) = await diagnosticsHandler.handleBenchmarkDiagnostics()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        default:
            return false
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func handleChatRoutes(
        _ route: Router.Route,
        head: HTTPRequestHead,
        bodyData: Data?,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        cors: [(String, String)],
        closeAfter: Bool,
        log: inout LogContext,
        requestStart: Date
    ) async -> Bool {
        switch route {
        case .embeddings:
            log.isInference = true
            await handleOpenAIEmbeddingsRoute(
                head: head,
                bodyData: bodyData,
                ctxBound: ctxBound,
                loop: loop,
                cors: cors,
                closeAfter: closeAfter,
                log: &log
            )
            return true
        case .chatCompletions:
            log.isInference = true
            await handleOpenAIChatRoute(
                head: head,
                bodyData: bodyData,
                ctxBound: ctxBound,
                loop: loop,
                cors: cors,
                closeAfter: closeAfter,
                log: &log,
                requestStart: requestStart
            )
            return true
        case .anthropicMessages:
            log.isInference = true
            await handleAnthropicChatRoute(
                head: head,
                bodyData: bodyData,
                ctxBound: ctxBound,
                loop: loop,
                cors: cors,
                closeAfter: closeAfter,
                log: &log,
                requestStart: requestStart
            )
            return true
        case let .geminiGenerateContent(model):
            log.isInference = true
            log.model = model
            log.stream = false
            let priority = RequestPriority(headerValue: head.headers.first(name: "X-Request-Priority") ?? "normal")
            let (status, json, extraHeaders) = await geminiHandler.handleGenerateContent(
                model: model,
                body: bodyData,
                priority: priority,
                context: ctxBound,
                eventLoop: loop,
                forwardedSessionID: head.headers.first(name: ConversationSessionKey.headerName)
            )
            log.status = status
            if status.code == GeminiHandler.clientClosedStatus.code {
                log.finishReason = "cancelled"
            } else if
                let data = json.data(using: .utf8),
                let resp = try? JSONCoding.decode(GeminiModels.GenerateContentResponse.self, from: data)
            {
                log.promptTokens = resp.usageMetadata?.promptTokenCount
                log.completionTokens = resp.usageMetadata?.candidatesTokenCount
                log.finishReason = resp.candidates?.first?.finishReason
                if let ct = resp.usageMetadata?.candidatesTokenCount, ct > 0 {
                    let d = Date().timeIntervalSince(requestStart)
                    if d > 0 {
                        log.tokensPerSecond = Double(ct) / d
                    }
                }
            }
            loop.execute {
                let ctx = ctxBound.value
                guard ctx.channel.isActive else { return }
                self.writeResponse(
                    context: ctx,
                    status: status,
                    headers: cors + [("Content-Type", "application/json")] + extraHeaders,
                    body: json,
                    closeAfter: closeAfter
                )
            }
            return true
        case let .geminiStreamGenerateContent(model):
            log.isInference = true
            log.model = model
            log.stream = true
            let priority = RequestPriority(headerValue: head.headers.first(name: "X-Request-Priority") ?? "normal")
            let usage = await geminiHandler.handleStreamGenerateContent(
                model: model,
                body: bodyData,
                priority: priority,
                context: ctxBound,
                eventLoop: loop,
                corsHeaders: cors,
                forwardedSessionID: head.headers.first(name: ConversationSessionKey.headerName)
            )
            log.promptTokens = usage.promptTokens
            log.completionTokens = usage.completionTokens
            if usage.cancelled {
                log.status = GeminiHandler.clientClosedStatus
                log.finishReason = "cancelled"
            }
            if let ct = usage.completionTokens, ct > 0 {
                let d = Date().timeIntervalSince(requestStart)
                if d > 0 {
                    log.tokensPerSecond = Double(ct) / d
                }
            }
            loop.execute { ctxBound.value.close(promise: nil) }
            return true
        default:
            return false
        }
    }

    private func handleOpenAIEmbeddingsRoute(
        head: HTTPRequestHead,
        bodyData: Data?,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        cors: [(String, String)],
        closeAfter: Bool,
        log: inout LogContext
    ) async {
        let priority = RequestPriority(headerValue: head.headers.first(name: "X-Request-Priority") ?? "normal")
        let request = bodyData.flatMap { try? JSONCoding.decode(OpenAIModels.EmbeddingRequest.self, from: $0) }
        log.model = request?.model
        let (status, json, extraHeaders) = await openAIHandler.handleEmbeddings(body: bodyData, priority: priority)
        log.status = status
        if
            let data = json.data(using: .utf8),
            let response = try? JSONCoding.decode(OpenAIModels.EmbeddingResponse.self, from: data)
        {
            log.promptTokens = response.usage.promptTokens
            log.completionTokens = response.usage.completionTokens
        }
        loop.execute {
            let ctx = ctxBound.value
            guard ctx.channel.isActive else { return }
            self.writeResponse(
                context: ctx,
                status: status,
                headers: cors + [("Content-Type", "application/json")] + extraHeaders,
                body: json,
                closeAfter: closeAfter
            )
        }
    }

    private func handleOpenAIChatRoute(
        head: HTTPRequestHead,
        bodyData: Data?,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        cors: [(String, String)],
        closeAfter: Bool,
        log: inout LogContext,
        requestStart: Date
    ) async {
        let priority = RequestPriority(headerValue: head.headers.first(name: "X-Request-Priority") ?? "normal")
        let chatReq = bodyData.flatMap { try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: $0) }
        log.model = chatReq?.model
        log.stream = chatReq?.stream ?? false
        if chatReq?.stream == true {
            let streamUsage = await openAIHandler.handleChatCompletionStream(
                body: bodyData,
                priority: priority,
                context: ctxBound,
                eventLoop: loop,
                corsHeaders: cors,
                forwardedSessionID: head.headers.first(name: ConversationSessionKey.headerName)
            )
            log.promptTokens = streamUsage.promptTokens
            log.completionTokens = streamUsage.completionTokens
            log.queueWaitMs = streamUsage.queueWaitMs
            log.rejectedToolCalls = streamUsage.rejectedToolCalls.flatMap { $0 > 0 ? $0 : nil }
            if streamUsage.cancelled {
                log.status = OpenAIHandler.clientClosedStatus
                log.finishReason = "cancelled"
            }
            if let ct = streamUsage.completionTokens, ct > 0 {
                let d = Date().timeIntervalSince(requestStart)
                if d > 0 {
                    log.tokensPerSecond = Double(ct) / d
                }
            }
            loop.execute { ctxBound.value.close(promise: nil) }
        } else {
            let (status, json, extraHeaders) = await openAIHandler.handleChatCompletionWithHeaders(
                body: bodyData,
                priority: priority,
                context: ctxBound,
                eventLoop: loop,
                forwardedSessionID: head.headers.first(name: ConversationSessionKey.headerName)
            )
            log.status = status
            if status.code == OpenAIHandler.clientClosedStatus.code {
                log.finishReason = "cancelled"
            }
            if
                let data = json.data(using: .utf8), let resp = try? JSONCoding.decode(
                    OpenAIModels.ChatCompletionResponse.self,
                    from: data
                )
            {
                log.model = resp.model
                log.promptTokens = resp.usage?.promptTokens
                log.completionTokens = resp.usage?.completionTokens
                log.finishReason = resp.choices.first?.finishReason
                log.queueWaitMs = resp.usage?.xQueueWaitMs
                log.rejectedToolCalls = resp.usage?.xRejectedToolCalls.flatMap { $0 > 0 ? $0 : nil }
                if let ct = resp.usage?.completionTokens, ct > 0 {
                    let d = Date().timeIntervalSince(requestStart)
                    if d > 0 {
                        log.tokensPerSecond = Double(ct) / d
                    }
                }
            }
            loop.execute {
                let ctx = ctxBound.value
                guard ctx.channel.isActive else { return }
                self.writeResponse(
                    context: ctx,
                    status: status,
                    headers: cors + [("Content-Type", "application/json")] + extraHeaders,
                    body: json,
                    closeAfter: closeAfter
                )
            }
        }
    }

    private func handleAnthropicChatRoute(
        head: HTTPRequestHead,
        bodyData: Data?,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        cors: [(String, String)],
        closeAfter: Bool,
        log: inout LogContext,
        requestStart: Date
    ) async {
        let priority = RequestPriority(headerValue: head.headers.first(name: "X-Request-Priority") ?? "normal")
        let req = bodyData.flatMap { try? JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: $0) }
        log.model = req?.model
        log.stream = req?.stream ?? false
        if req?.stream == true {
            let usage = await anthropicHandler.handleMessagesStream(
                body: bodyData,
                priority: priority,
                context: ctxBound,
                eventLoop: loop,
                corsHeaders: cors,
                forwardedSessionID: head.headers.first(name: ConversationSessionKey.headerName)
            )
            log.promptTokens = usage.promptTokens
            log.completionTokens = usage.completionTokens
            if usage.cancelled {
                log.status = AnthropicHandler.clientClosedStatus
                log.finishReason = "cancelled"
            }
            if let ct = usage.completionTokens, ct > 0 {
                let d = Date().timeIntervalSince(requestStart)
                if d > 0 {
                    log.tokensPerSecond = Double(ct) / d
                }
            }
            loop.execute { ctxBound.value.close(promise: nil) }
        } else {
            let (status, json, extraHeaders) = await anthropicHandler.handleMessages(
                body: bodyData,
                priority: priority,
                context: ctxBound,
                eventLoop: loop,
                forwardedSessionID: head.headers.first(name: ConversationSessionKey.headerName)
            )
            log.status = status
            if status.code == AnthropicHandler.clientClosedStatus.code {
                log.finishReason = "cancelled"
            }
            if
                let data = json.data(using: .utf8), let resp = try? JSONCoding.decode(
                    AnthropicModels.MessagesResponse.self,
                    from: data
                )
            {
                log.promptTokens = resp.usage.inputTokens
                log.completionTokens = resp.usage.outputTokens
                log.finishReason = resp.stopReason
                if resp.usage.outputTokens > 0 {
                    let d = Date().timeIntervalSince(requestStart)
                    if d > 0 {
                        log.tokensPerSecond = Double(resp.usage.outputTokens) / d
                    }
                }
            }
            loop.execute {
                let ctx = ctxBound.value
                guard ctx.channel.isActive else { return }
                self.writeResponse(
                    context: ctx,
                    status: status,
                    headers: cors + [("Content-Type", "application/json")] + extraHeaders,
                    body: json,
                    closeAfter: closeAfter
                )
            }
        }
    }

    private func handleSettingsRoutes(
        _ route: Router.Route,
        bodyData: Data?,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        cors: [(String, String)],
        closeAfter: Bool,
        log: inout LogContext
    ) async -> Bool {
        switch route {
        case .v1SettingsGet:
            log.shouldLog = false
            let (status, body) = await settingsHandler.handleGet()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1SettingsPut:
            let (status, body) = await settingsHandler.handlePut(body: bodyData)
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1SettingsPatch:
            let (status, body) = await settingsHandler.handlePatch(body: bodyData)
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        default:
            return false
        }
    }

    private func handleProviderRoutes(
        _ route: Router.Route,
        bodyData: Data?,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        cors: [(String, String)],
        closeAfter: Bool,
        log: inout LogContext
    ) async -> Bool {
        switch route {
        case .v1ProvidersGet:
            log.shouldLog = false
            let (status, body) = await providersHandler.handleGet()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1ProvidersUpsert:
            let (status, body) = await providersHandler.handleUpsert(body: bodyData)
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case let .v1ProvidersDelete(name):
            let (status, body) = await providersHandler.handleDelete(name: name)
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1ProvidersHealth:
            log.shouldLog = false
            let (status, body) = await providersHandler.handleAllHealth()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case let .v1ProviderHealth(name):
            log.shouldLog = false
            let (status, body) = await providersHandler.handleHealth(name: name)
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case let .v1ProviderModelsGet(name):
            log.shouldLog = false
            let (status, body) = await modelsHandler.handleGetRemoteProvider(name: name)
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        default:
            return false
        }
    }

    private func handleModelsRoutes(
        _ route: Router.Route,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        cors: [(String, String)],
        closeAfter: Bool,
        log: inout LogContext
    ) async -> Bool {
        switch route {
        case .models:
            log.shouldLog = false
            let json = await openAIHandler.handleModels()
            sendJSON(status: .ok, body: json, corsHeaders: cors, loop: loop, ctxBound: ctxBound, closeAfter: closeAfter)
            return true
        case .v1ModelsHealth:
            log.shouldLog = false
            let (status, body) = await modelsHandler.handleHealth()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1ModelsLocalGet:
            log.shouldLog = false
            let (status, body) = await modelsHandler.handleGetLocal()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1ModelsLocalHealth:
            log.shouldLog = false
            let (status, body) = await modelsHandler.handleLocalHealth()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1ModelsRemoteGet:
            log.shouldLog = false
            let (status, body) = await modelsHandler.handleGetRemote()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1ModelsRemoteHealth:
            log.shouldLog = false
            let (status, body) = await modelsHandler.handleRemoteHealth()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1ModelsUnload:
            log.shouldLog = false
            let (status, body) = await modelsHandler.handleUnload()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        default:
            return false
        }
    }

    private func handleMCPRoutes(
        _ route: Router.Route,
        head: HTTPRequestHead,
        bodyData: Data?,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        cors: [(String, String)],
        closeAfter: Bool,
        log: inout LogContext
    ) async -> Bool {
        switch route {
        case .v1MCPServersGet:
            log.shouldLog = false
            let (status, body) = await mcpServersHandler.handleGet()
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .v1MCPServersUpsert:
            let (status, body) = await mcpServersHandler.handleUpsert(body: bodyData)
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case let .v1MCPServersDelete(name):
            let (status, body) = await mcpServersHandler.handleDelete(name: name)
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case let .v1MCPServerHealth(name):
            log.shouldLog = false
            let (status, body) = await mcpServersHandler.handleServerHealth(name: name)
            log.status = status
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .mcpHealth:
            log.shouldLog = false
            let (status, body) = mcpHandler.handleHealth()
            sendJSON(
                status: status,
                body: body,
                corsHeaders: cors,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: closeAfter
            )
            return true
        case .mcpStatus, .mcpTools, .v1MCPToolsSearch, .mcpCall, .v1MCPMessage:
            log.shouldLog = false
            await dispatchMCPRoute(
                route,
                head: head,
                bodyData: bodyData,
                bound: ctxBound,
                loop: loop,
                cors: cors,
                closeAfter: closeAfter,
                log: &log
            )
            return true
        default:
            return false
        }
    }

    private func dispatchMCPRoute(
        _ route: Router.Route,
        head: HTTPRequestHead,
        bodyData: Data?,
        bound: NIOLoopBound<ChannelHandlerContext>,
        loop: EventLoop,
        cors: [(String, String)],
        closeAfter: Bool,
        log: inout LogContext
    ) async {
        guard currentConfig().mcpEnabled else {
            log.status = .notFound
            sendJSON(
                status: .notFound,
                body: #"{"error":"MCP disabled"}"#,
                corsHeaders: cors,
                loop: loop,
                ctxBound: bound,
                closeAfter: closeAfter
            )
            return
        }
        let (code, json): (HTTPResponseStatus, String)
        switch route {
        case .v1MCPMessage:
            await MCPTransportAdapter.handleRequest(
                method: head.method,
                path: head.uri,
                headers: head.headers,
                bodyData: bodyData,
                mcpService: mcpServiceProvider() ?? NullMCPService(),
                ctxBound: bound,
                loop: loop,
                corsHeaders: cors,
                closeAfter: closeAfter
            )
            return
        case .mcpStatus: (code, json) = await mcpHandler.handleStatus()
        case .mcpTools: (code, json) = await mcpHandler.handleListTools()
        case .v1MCPToolsSearch:
            let components = URLComponents(string: head.uri)
            let queryItems = components?.queryItems ?? []
            (code, json) = await mcpHandler.handleSearchTools(queryItems: queryItems)
        case .mcpCall: (code, json) = await mcpHandler.handleCallTool(body: bodyData)
        default: return
        }
        log.status = code
        sendJSON(status: code, body: json, corsHeaders: cors, loop: loop, ctxBound: bound, closeAfter: closeAfter)
    }

    private func sendJSON(
        status: HTTPResponseStatus,
        body: String,
        corsHeaders: [(String, String)],
        loop: EventLoop,
        ctxBound: NIOLoopBound<ChannelHandlerContext>,
        closeAfter: Bool
    ) {
        loop.execute {
            let ctx = ctxBound.value
            guard ctx.channel.isActive else { return }
            self.writeResponse(
                context: ctx,
                status: status,
                headers: corsHeaders,
                body: body,
                isJSON: true,
                closeAfter: closeAfter
            )
        }
    }

    /// Sends the shutdown acknowledgement and terminates the process only
    /// after the response bytes have flushed and the connection has closed.
    private func sendShutdownResponse(
        status: HTTPResponseStatus,
        body: String,
        corsHeaders: [(String, String)],
        loop: EventLoop,
        ctxBound: NIOLoopBound<ChannelHandlerContext>
    ) {
        guard let terminator = processTerminator else {
            sendJSON(
                status: status,
                body: body,
                corsHeaders: corsHeaders,
                loop: loop,
                ctxBound: ctxBound,
                closeAfter: true
            )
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

    private func respond(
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

    private func writeResponse(
        context: ChannelHandlerContext,
        version: HTTPVersion = .http1_1,
        status: HTTPResponseStatus,
        headers: [(String, String)],
        body: String,
        isJSON: Bool = false,
        closeAfter: Bool,
        onClosed: (@Sendable () -> Void)? = nil
    ) {
        let loopBoundContext = context.loopBound
        var responseHead = HTTPResponseHead(version: version, status: status)
        var nioHeaders = HTTPHeaders()
        for (name, value) in headers {
            nioHeaders.add(name: name, value: value)
        }

        if isJSON {
            nioHeaders.add(name: "Content-Type", value: "application/json")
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

    private func resetParseState() {
        stateRef.value.requestHead = nil
        stateRef.value.requestBodyBuffer = nil
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        stateRef.value.channelCancelled = true
        stateRef.value.pending.removeAll()
        stateRef.value.runningTask?.cancel()
        stateRef.value.runningTask = nil
        context.fireChannelInactive()
    }
}
