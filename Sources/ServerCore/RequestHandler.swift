import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1

final class RequestHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    let config: ServerConfig
    let currentConfig: @Sendable () -> ServerConfig
    private let maxBodySizeBytes: Int
    let logStore: RequestLogStore?
    let inferenceLogStore: RequestLogStore?
    let stateRef: NIOLoopBound<RequestChannelState>

    let openAIHandler: OpenAIHandler
    let anthropicHandler: AnthropicHandler
    let geminiHandler: GeminiHandler
    let mcpHandler: MCPHandler
    let lifecycleHandler: LifecycleHandler
    let processTerminator: (@Sendable () -> Void)?
    let settingsHandler: SettingsHandler
    let providersHandler: ProvidersHandler
    let modelsHandler: ModelsHandler
    let mcpServersHandler: MCPServersHandler
    let diagnosticsHandler: DiagnosticsHandler
    let metricsHandler: MetricsHandler
    let mcpServiceProvider: @Sendable () -> (any MCPService)?

    init(dependencies deps: RequestHandlerDependencies, eventLoop: EventLoop) {
        config = deps.config
        maxBodySizeBytes = deps.config.maxBodySizeBytes
        logStore = deps.logStore
        inferenceLogStore = deps.inferenceLogStore
        let capturedMCP = deps.mcpService
        let getMCP: @Sendable () -> (any MCPService)? = deps.mcpServiceProvider ?? { capturedMCP }
        mcpServiceProvider = getMCP
        stateRef = NIOLoopBound(RequestChannelState(), eventLoop: eventLoop)

        let throwingMutator = deps.configMutator ?? { $0 }
        let getConfig = deps.configProvider ?? { deps.config }
        currentConfig = getConfig
        openAIHandler = OpenAIHandler(modelService: deps.modelService, localModelLister: deps.localModelLister)
        anthropicHandler = AnthropicHandler(modelService: deps.modelService)
        geminiHandler = GeminiHandler(modelService: deps.modelService)
        mcpHandler = MCPHandler(mcpService: { getMCP() ?? NullMCPService() })
        lifecycleHandler = LifecycleHandler(shutdown: deps.shutdownHandler ?? {}, reload: deps.reloadHandler ?? {})
        processTerminator = deps.processTerminator
        settingsHandler = SettingsHandler(
            currentConfig: getConfig,
            mutate: throwingMutator,
            diskLoader: deps.diskLoader
        )
        providersHandler = ProvidersHandler(currentConfig: getConfig, mutate: throwingMutator)
        modelsHandler = Self.makeModelsHandler(deps)
        mcpServersHandler = MCPServersHandler(
            currentConfig: getConfig,
            mutate: throwingMutator,
            mcpService: deps.mcpService,
            mcpServiceProvider: getMCP
        )
        let diagnosticLister = deps.diagnosticModelLister
            ?? deps.localModelLister
            ?? { await deps.modelService.listModels() }
        diagnosticsHandler = DiagnosticsHandler(
            statsProvider: { await deps.modelService.prefixCacheStats() },
            runtimeProvider: { await deps.modelService.localRuntimeDiagnostics() },
            distributedProvider: { await deps.modelService.distributedInferenceDiagnostics() },
            modelsProvider: {
                async let models = diagnosticLister()
                async let runtime = deps.modelService.localRuntimeDiagnostics()
                return await ModelsDiagnostics(models: models, activeModelID: runtime.activeModelID)
            },
            memoryProvider: { await deps.modelService.localMemoryDiagnostics() },
            benchmarksProvider: { await deps.modelService.latestBenchmarkDiagnostics() }
        )
        metricsHandler = MetricsHandler(
            metricsProvider: { await deps.modelService.localMetricsSnapshot() },
            processStartTime: deps.processStartTime
        )
    }

    private static func makeModelsHandler(_ deps: RequestHandlerDependencies) -> ModelsHandler {
        let localLister = deps.localModelLister ?? { await deps.modelService.listModels() }
        let remoteLister = deps.remoteModelLister ?? { [] }
        return ModelsHandler(
            localLister: localLister,
            remoteLister: remoteLister,
            modelsDirectory: deps.config.modelsDirectory,
            remoteProviderLister: deps.remoteProviderLister ?? { _ in [] },
            modelCounter: { ModelDiscovery().countModels(at: deps.config.modelsDirectory) },
            remoteModelCounter: deps.remoteModelCounter ?? { await remoteLister().count },
            unloadCachedModels: { try await deps.modelService.unloadCachedModels() }
        )
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case let .head(head):
            let rawLength = head.headers.first(name: "Content-Length").flatMap(Int.init) ?? 0
            if rawLength > maxBodySizeBytes {
                rejectPayloadTooLarge(context: context)
                return
            }
            let buffer = context.channel.allocator.buffer(capacity: max(0, rawLength))
            stateRef.value.parseState = .collecting(head: head, buffer: buffer)
        case var .body(buffer):
            handleBody(&buffer, context: context)
        case .end:
            handleEnd(context: context)
        }
    }

    private func handleBody(_ buffer: inout ByteBuffer, context: ChannelHandlerContext) {
        switch stateRef.value.parseState {
        case .rejected:
            return
        case .idle:
            guard buffer.readableBytes <= maxBodySizeBytes else {
                rejectPayloadTooLarge(context: context)
                return
            }
        case .collecting(let head, var existing):
            guard existing.writerIndex + buffer.readableBytes <= maxBodySizeBytes else {
                rejectPayloadTooLarge(context: context)
                return
            }
            existing.writeBuffer(&buffer)
            stateRef.value.parseState = .collecting(head: head, buffer: existing)
        }
    }

    private func handleEnd(context: ChannelHandlerContext) {
        switch stateRef.value.parseState {
        case .rejected:
            return
        case .idle:
            respond(context: context, status: .badRequest, headers: [], body: "Bad Request", closeAfter: true)
        case .collecting(let head, var buffer):
            stateRef.value.parseState = .idle
            enqueueCollectedRequest(head: head, buffer: &buffer, context: context)
        }
    }

    private func rejectPayloadTooLarge(context: ChannelHandlerContext) {
        stateRef.value.parseState = .rejected
        respond(context: context, status: .payloadTooLarge, headers: [], body: "Payload Too Large", closeAfter: true)
        context.close(promise: nil)
    }

    private func enqueueCollectedRequest(
        head: HTTPRequestHead,
        buffer: inout ByteBuffer,
        context: ChannelHandlerContext
    ) {
        let corsHeaders = RequestPolicy.corsHeaders(for: head, config: config)
        let closeAfter = HTTPConnectionPolicy.shouldClose(
            version: head.version,
            requestConnectionHeader: head.headers.first(name: "connection")
        )
        if head.method == .OPTIONS {
            let preflightHeaders = RequestPolicy.corsHeaders(for: head, config: config, isPreflight: true)
            respond(context: context, status: .noContent, headers: preflightHeaders, body: "", closeAfter: closeAfter)
            return
        }
        if
            let error = RequestPolicy
                .authError(for: head, config: config, remoteAddress: context.channel.remoteAddress)
        {
            respond(
                context: context,
                status: .unauthorized,
                headers: corsHeaders,
                body: error,
                isJSON: true,
                closeAfter: closeAfter
            )
            return
        }
        let path = Router.normalize(head.uri)
        let bodyData = buffer.withUnsafeReadableBytes { Data($0) }
        let loop = context.eventLoop
        let queued = QueuedRequest(
            head: head,
            bodyData: bodyData,
            corsHeaders: corsHeaders,
            path: path,
            route: Router.route(method: head.method, path: path),
            closeAfter: closeAfter,
            requestStart: Date(),
            peerAddress: context.channel.remoteAddress?.description,
            ctxBound: NIOLoopBound(context, eventLoop: loop),
            loop: loop
        )
        stateRef.value.pending.append(queued)
        startNextQueuedRequest()
    }

    func errorCaught(context: ChannelHandlerContext, error _: Error) {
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
