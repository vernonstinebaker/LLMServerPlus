import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1
import NIOPosix

public final class ConfigBox: @unchecked Sendable {
    public var config: ServerConfig

    public init(_ config: ServerConfig) {
        self.config = config
    }
}

public actor LLMServer {
    private var group: MultiThreadedEventLoopGroup?
    private var channel: Channel?

    public let port: Int
    private var modelService: any ModelService
    private var mcpService: (any MCPService)?
    private var config: ServerConfig
    public nonisolated let configBox: ConfigBox
    public nonisolated let logStore: RequestLogStore
    public nonisolated let inferenceLogStore: RequestLogStore
    private var localModelLister: (@Sendable () async -> [ModelInfo])?
    private var diagnosticModelLister: (@Sendable () async -> [ModelInfo])?
    private var remoteModelLister: (@Sendable () async -> [ModelInfo])?
    private var remoteProviderLister: (@Sendable (String) async -> [ModelInfo])?
    private var remoteModelCounter: (@Sendable () async -> Int)?
    private let modelServiceFactory: (@Sendable (ServerConfig) async -> any ModelService)?
    private let localModelListerFactory: (@Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]))?
    private let diagnosticModelListerFactory: (@Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]))?
    private let remoteModelListerFactory: (@Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]))?
    private let remoteProviderListerFactory: (@Sendable (ServerConfig) async
        -> (@Sendable (String) async -> [ModelInfo]))?
    private let remoteModelCounterFactory: (@Sendable (ServerConfig) async -> (@Sendable () async -> Int))?
    private let persist: @Sendable (ServerConfig) throws -> Void
    private let diskLoader: (@Sendable () -> ServerConfig?)?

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
        logFileURL: URL? = nil,
        inferenceLogFileURL: URL? = nil
    ) {
        self.config = config
        configBox = ConfigBox(config)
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
        logStore = RequestLogStore(logFileURL: logFileURL)
        inferenceLogStore = RequestLogStore(
            logFileURL: inferenceLogFileURL,
            shouldCompactPersistedFile: false
        )
    }

    public static func eventLoopThreadCount() -> Int {
        min(System.coreCount, 4)
    }

    public var currentConfig: ServerConfig {
        config
    }

    public var currentModelServiceTag: String {
        if let tagged = modelService as? TaggedModelService {
            return tagged.tag
        }
        return ""
    }

    private let mcpServiceFactory: (@Sendable (ServerConfig) async -> (any MCPService)?)?

    public func applyReload(
        config newConfig: ServerConfig,
        mcpService newMCPService: (any MCPService)?,
        modelService newModelService: (any ModelService)? = nil,
        remoteModelLister newRemoteModelLister: (@Sendable () async -> [ModelInfo])? = nil,
        remoteProviderLister newRemoteProviderLister: (@Sendable (String) async -> [ModelInfo])? = nil,
        remoteModelCounter newRemoteModelCounter: (@Sendable () async -> Int)? = nil
    ) async {
        let preservedPort = channel?.localAddress?.port ?? config.port
        let preservedHost = config.listenHost
        let previousMCPService = mcpService
        config = newConfig.with(port: preservedPort).with(listenHost: preservedHost)
        configBox.config = config
        if let svc = newModelService {
            modelService = svc
        }
        if let lister = newRemoteModelLister {
            remoteModelLister = lister
        }
        if let lister = newRemoteProviderLister {
            remoteProviderLister = lister
        }
        if let counter = newRemoteModelCounter {
            remoteModelCounter = counter
        }

        if let previousMCPService, !Self.isSameMCPService(previousMCPService, newMCPService) {
            await previousMCPService.stopProxyServer()
        }

        mcpService = newMCPService

        if let newMCPService, !Self.isSameMCPService(previousMCPService, newMCPService) {
            try? await newMCPService.startProxyServer()
        }
    }

    func currentHandlerDependencies()
        -> (
            modelService: any ModelService,
            mcpService: (any MCPService)?,
            config: ServerConfig,
            logStore: RequestLogStore,
            inferenceLogStore: RequestLogStore,
            localModelLister: (@Sendable () async -> [ModelInfo])?,
            diagnosticModelLister: (@Sendable () async -> [ModelInfo])?,
            remoteModelLister: (@Sendable () async -> [ModelInfo])?,
            remoteProviderLister: (@Sendable (String) async -> [ModelInfo])?,
            remoteModelCounter: (@Sendable () async -> Int)?
        )
    {
        (
            modelService,
            mcpService,
            config,
            logStore,
            inferenceLogStore,
            localModelLister,
            diagnosticModelLister,
            remoteModelLister,
            remoteProviderLister,
            remoteModelCounter
        )
    }

    public func applyConfig(_ newConfig: ServerConfig) async throws -> ServerConfig {
        let preservedPort = channel?.localAddress?.port ?? config.port
        let preservedHost = config.listenHost
        let previousMCPService = mcpService
        config = newConfig.with(port: preservedPort).with(listenHost: preservedHost)
        configBox.config = config
        try persist(config)
        if let factory = modelServiceFactory {
            modelService = await factory(config)
        }
        if let factory = mcpServiceFactory {
            let rebuiltMCPService = await factory(config)

            if let previousMCPService, !Self.isSameMCPService(previousMCPService, rebuiltMCPService) {
                await previousMCPService.stopProxyServer()
            }

            mcpService = rebuiltMCPService

            if let rebuiltMCPService, !Self.isSameMCPService(previousMCPService, rebuiltMCPService) {
                do {
                    try await rebuiltMCPService.startProxyServer()
                } catch {
                    print("Failed to start MCP proxy server: \(error)")
                }
            }
        }
        if let listerFactory = localModelListerFactory {
            localModelLister = await listerFactory(config)
        }
        if let listerFactory = diagnosticModelListerFactory {
            diagnosticModelLister = await listerFactory(config)
        }
        if let listerFactory = remoteModelListerFactory {
            remoteModelLister = await listerFactory(config)
        }
        if let listerFactory = remoteProviderListerFactory {
            remoteProviderLister = await listerFactory(config)
        }
        if let counterFactory = remoteModelCounterFactory {
            remoteModelCounter = await counterFactory(config)
        }
        return config
    }

    public func start() async throws -> Int {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: Self.eventLoopThreadCount())
        self.group = group

        let bootstrap = ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.backlog, value: 256)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { [weak self] channel in
                let futureHandler: EventLoopFuture<Void>
                if let self {
                    let promise = channel.eventLoop.makePromise(of: Void.self)
                    Task {
                        let deps = await self.currentHandlerDependencies()
                        let configMutator: @Sendable (ServerConfig) async throws
                            -> ServerConfig = { [weak server = self] newConfig in
                                guard let server else { return newConfig }
                                return try await server.applyConfig(newConfig)
                            }
                        let shutdownHandler: @Sendable () async -> Void = { [weak server = self] in
                            guard let server else { return }
                            try? await server.stop()
                            exit(0)
                        }
                        let capturedBox = configBox
                        let configProvider: @Sendable () -> ServerConfig = {
                            capturedBox.config
                        }
                        channel.pipeline.configureHTTPServerPipeline().flatMap {
                            channel.pipeline.addHandler(
                                RequestHandler(
                                    modelService: deps.modelService,
                                    config: deps.config,
                                    eventLoop: channel.eventLoop,
                                    mcpService: deps.mcpService,
                                    logStore: deps.logStore,
                                    inferenceLogStore: deps.inferenceLogStore,
                                    configMutator: configMutator,
                                    shutdownHandler: shutdownHandler,
                                    localModelLister: deps.localModelLister,
                                    diagnosticModelLister: deps.diagnosticModelLister,
                                    remoteModelLister: deps.remoteModelLister,
                                    remoteProviderLister: deps.remoteProviderLister,
                                    remoteModelCounter: deps.remoteModelCounter,
                                    configProvider: configProvider,
                                    diskLoader: self.diskLoader
                                )
                            )
                        }.cascade(to: promise)
                    }
                    futureHandler = promise.futureResult
                } else {
                    futureHandler = channel.eventLoop.makeFailedFuture(ServerError.bindFailed("Server deallocated"))
                }
                return futureHandler
            }
            .childChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(ChannelOptions.socketOption(.tcp_nodelay), value: 1)
            .childChannelOption(ChannelOptions.maxMessagesPerRead, value: 16)
            .childChannelOption(ChannelOptions.recvAllocator, value: AdaptiveRecvByteBufferAllocator())

        let ch = try await bootstrap.bind(host: config.listenHost, port: port).get()
        channel = ch

        guard let addr = ch.localAddress, let boundPort = addr.port else {
            throw ServerError.bindFailed("Could not determine bound port")
        }
        config = config.with(port: boundPort)
        configBox.config = config
        return boundPort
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

    private static func isSameMCPService(
        _ lhs: (any MCPService)?,
        _ rhs: (any MCPService)?
    ) -> Bool {
        guard let lhs, let rhs else { return false }
        return ObjectIdentifier(lhs as AnyObject) == ObjectIdentifier(rhs as AnyObject)
    }
}

public enum ServerError: Error, Sendable {
    case bindFailed(String)
}

public protocol TaggedModelService: ModelService {
    var tag: String { get }
}
