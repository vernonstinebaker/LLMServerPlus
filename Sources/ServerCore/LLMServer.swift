import Foundation
import LLMServerModels
import NIOCore
import NIOHTTP1
import NIOPosix

public actor LLMServer {
    private var group: MultiThreadedEventLoopGroup?
    var channel: Channel?

    public let port: Int
    var modelService: any ModelService
    var mcpService: (any MCPService)?
    var config: ServerConfig
    public nonisolated let configBox: ConfigBox
    public nonisolated let mcpServiceBox: MCPServiceBox
    public nonisolated let logStore: RequestLogStore
    public nonisolated let inferenceLogStore: RequestLogStore
    public nonisolated let processStartTime: Double
    var localModelLister: (@Sendable () async -> [ModelInfo])?
    var diagnosticModelLister: (@Sendable () async -> [ModelInfo])?
    var remoteModelLister: (@Sendable () async -> [ModelInfo])?
    var remoteProviderLister: (@Sendable (String) async -> [ModelInfo])?
    var remoteModelCounter: (@Sendable () async -> Int)?
    let modelServiceFactory: (@Sendable (ServerConfig) async -> any ModelService)?
    let localModelListerFactory: (@Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]))?
    let diagnosticModelListerFactory: (@Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]))?
    let remoteModelListerFactory: (@Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]))?
    let remoteProviderListerFactory: (@Sendable (ServerConfig) async -> (@Sendable (String) async -> [ModelInfo]))?
    let remoteModelCounterFactory: (@Sendable (ServerConfig) async -> (@Sendable () async -> Int))?
    let mcpServiceFactory: (@Sendable (ServerConfig) async -> (any MCPService)?)?
    let persist: @Sendable (ServerConfig) throws -> Void
    let diskLoader: (@Sendable () -> ServerConfig?)?
    private let processTerminator: @Sendable () -> Void

    public init(
        config: ServerConfig,
        modelService: any ModelService,
        mcpService: (any MCPService)? = nil,
        localModelLister: (@Sendable () async -> [ModelInfo])? = nil,
        diagnosticModelLister: (@Sendable () async -> [ModelInfo])? = nil,
        remoteModelLister: (@Sendable () async -> [ModelInfo])? = nil,
        remoteProviderLister: (@Sendable (String) async -> [ModelInfo])? = nil,
        remoteModelCounter: (@Sendable () async -> Int)? = nil,
        modelServiceFactory: (@Sendable (ServerConfig) async -> any ModelService)? = nil,
        localModelListerFactory: (@Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]))? = nil,
        diagnosticModelListerFactory: (@Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]))? = nil,
        remoteModelListerFactory: (@Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]))? = nil,
        remoteProviderListerFactory: (@Sendable (ServerConfig) async
            -> (@Sendable (String) async -> [ModelInfo]))? = nil,
        remoteModelCounterFactory: (@Sendable (ServerConfig) async -> (@Sendable () async -> Int))? = nil,
        mcpServiceFactory: (@Sendable (ServerConfig) async -> (any MCPService)?)? = nil,
        persist: (@Sendable (ServerConfig) throws -> Void)? = nil,
        diskLoader: (@Sendable () -> ServerConfig?)? = nil,
        processTerminator: (@Sendable () -> Void)? = nil,
        logFileURL: URL? = nil,
        inferenceLogFileURL: URL? = nil
    ) {
        self.config = config
        configBox = ConfigBox(config)
        mcpServiceBox = MCPServiceBox(mcpService)
        port = config.port
        self.modelService = modelService
        self.mcpService = mcpService
        self.localModelLister = localModelLister
        self.diagnosticModelLister = diagnosticModelLister
        self.remoteModelLister = remoteModelLister
        self.remoteProviderLister = remoteProviderLister
        self.remoteModelCounter = remoteModelCounter
        self.modelServiceFactory = modelServiceFactory
        self.localModelListerFactory = localModelListerFactory
        self.diagnosticModelListerFactory = diagnosticModelListerFactory
        self.remoteModelListerFactory = remoteModelListerFactory
        self.remoteProviderListerFactory = remoteProviderListerFactory
        self.remoteModelCounterFactory = remoteModelCounterFactory
        self.mcpServiceFactory = mcpServiceFactory
        self.persist = persist ?? { try $0.save() }
        self.diskLoader = diskLoader ?? { try? ServerConfig.load().get() }
        self.processTerminator = processTerminator ?? { exit(0) }
        logStore = RequestLogStore(logFileURL: logFileURL)
        inferenceLogStore = RequestLogStore(logFileURL: inferenceLogFileURL, shouldCompactPersistedFile: false)
        processStartTime = Date().timeIntervalSince1970
    }

    public static func eventLoopThreadCount() -> Int {
        min(System.coreCount, 4)
    }

    public var currentConfig: ServerConfig {
        config
    }

    public var currentModelServiceTag: String {
        (modelService as? TaggedModelService)?.tag ?? ""
    }

    public func start() async throws -> Int {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: Self.eventLoopThreadCount())
        self.group = group

        let bootstrap = ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.backlog, value: 256)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { [weak self] channel in
                Self.initializeChildChannel(server: self, channel: channel)
            }
            .childChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(ChannelOptions.socketOption(.tcp_nodelay), value: 1)
            .childChannelOption(ChannelOptions.maxMessagesPerRead, value: 16)
            .childChannelOption(ChannelOptions.recvAllocator, value: AdaptiveRecvByteBufferAllocator())

        let ch = try await bootstrap.bind(host: config.listenHost, port: port).get()
        channel = ch
        guard let boundPort = ch.localAddress?.port else {
            throw ServerError.bindFailed("Could not determine bound port")
        }
        config = config.with(port: boundPort)
        configBox.update(config)
        return boundPort
    }

    private static func initializeChildChannel(server: LLMServer?, channel: Channel) -> EventLoopFuture<Void> {
        guard let server else {
            return channel.eventLoop.makeFailedFuture(ServerError.bindFailed("Server deallocated"))
        }
        let promise = channel.eventLoop.makePromise(of: Void.self)
        Task {
            let dependencies = await server.makeRequestHandlerDependencies()
            channel.pipeline.configureHTTPServerPipeline().flatMap {
                channel.pipeline.addHandler(
                    RequestHandler(dependencies: dependencies, eventLoop: channel.eventLoop)
                )
            }.cascade(to: promise)
        }
        return promise.futureResult
    }

    private func makeRequestHandlerDependencies() -> RequestHandlerDependencies {
        let deps = currentHandlerDependencies()
        let capturedBox = configBox
        let capturedMCP = mcpServiceBox
        return RequestHandlerDependencies(
            modelService: deps.modelService,
            config: deps.config,
            mcpService: deps.mcpService,
            logStore: deps.logStore,
            inferenceLogStore: deps.inferenceLogStore,
            configMutator: { [weak self] newConfig in
                guard let self else { return newConfig }
                return try await applyConfig(newConfig)
            },
            shutdownHandler: { [weak self] in
                guard let self else { return }
                await beginShutdown()
            },
            reloadHandler: { [weak self] in
                guard let self else { return }
                try await reloadFromDisk()
            },
            processTerminator: processTerminator,
            localModelLister: deps.localModelLister,
            diagnosticModelLister: deps.diagnosticModelLister,
            remoteModelLister: deps.remoteModelLister,
            remoteProviderLister: deps.remoteProviderLister,
            remoteModelCounter: deps.remoteModelCounter,
            configProvider: { capturedBox.config },
            diskLoader: diskLoader,
            mcpServiceProvider: { capturedMCP.service },
            processStartTime: processStartTime
        )
    }

    public func beginShutdown() async {
        guard let ch = channel else { return }
        channel = nil
        try? await ch.close().get()
    }

    public func stop() async throws {
        if let mcp = mcpService {
            await mcp.stopProxyServer()
        }
        if let ch = channel {
            try? await ch.close()
        }
        if let g = group {
            try? await g.shutdownGracefully()
        }
        channel = nil
        group = nil
    }

    public var isRunning: Bool {
        channel?.isActive ?? false
    }
}
