import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1
import NIOPosix
import os

public final class ConfigBox: @unchecked Sendable {
    private let state: OSAllocatedUnfairLock<ServerConfig>

    public init(_ config: ServerConfig) {
        state = OSAllocatedUnfairLock(initialState: config)
    }

    public var config: ServerConfig {
        state.withLock { $0 }
    }

    public func update(_ newConfig: ServerConfig) {
        state.withLock { $0 = newConfig }
    }
}

public final class MCPServiceBox: @unchecked Sendable {
    private let state: OSAllocatedUnfairLock<(any MCPService)?>

    public init(_ service: (any MCPService)?) {
        state = OSAllocatedUnfairLock(initialState: service)
    }

    public var service: (any MCPService)? {
        state.withLock { $0 }
    }

    public func update(_ service: (any MCPService)?) {
        state.withLock { $0 = service }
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
    public nonisolated let mcpServiceBox: MCPServiceBox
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
        let effectiveConfig = newConfig.with(port: preservedPort).with(listenHost: preservedHost)
        config = effectiveConfig
        configBox.update(effectiveConfig)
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
        mcpService = newMCPService
        mcpServiceBox.update(newMCPService)

        if let previousMCPService, !Self.isSameMCPService(previousMCPService, newMCPService) {
            await previousMCPService.stopProxyServer()
        }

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

    private struct RebuiltDependencies {
        var modelService: any ModelService
        var mcpService: (any MCPService)?
        var localModelLister: (@Sendable () async -> [ModelInfo])?
        var diagnosticModelLister: (@Sendable () async -> [ModelInfo])?
        var remoteModelLister: (@Sendable () async -> [ModelInfo])?
        var remoteProviderLister: (@Sendable (String) async -> [ModelInfo])?
        var remoteModelCounter: (@Sendable () async -> Int)?
    }

    private func effectiveCandidate(from newConfig: ServerConfig) -> ServerConfig {
        let preservedPort = channel?.localAddress?.port ?? config.port
        let preservedHost = config.listenHost
        return newConfig.with(port: preservedPort).with(listenHost: preservedHost)
    }

    /// Builds replacement dependencies from the factories against `candidate`.
    /// The live snapshot remains untouched while this runs, so a failure below
    /// leaves serving state coherent.
    private func rebuiltDependencies(for candidate: ServerConfig) async -> RebuiltDependencies {
        var deps = RebuiltDependencies(
            modelService: modelService,
            mcpService: mcpService,
            localModelLister: localModelLister,
            diagnosticModelLister: diagnosticModelLister,
            remoteModelLister: remoteModelLister,
            remoteProviderLister: remoteProviderLister,
            remoteModelCounter: remoteModelCounter
        )
        if let factory = modelServiceFactory {
            deps.modelService = await factory(candidate)
        }
        if let factory = mcpServiceFactory {
            deps.mcpService = await factory(candidate)
        }
        if let listerFactory = localModelListerFactory {
            deps.localModelLister = await listerFactory(candidate)
        }
        if let listerFactory = diagnosticModelListerFactory {
            deps.diagnosticModelLister = await listerFactory(candidate)
        }
        if let listerFactory = remoteModelListerFactory {
            deps.remoteModelLister = await listerFactory(candidate)
        }
        if let listerFactory = remoteProviderListerFactory {
            deps.remoteProviderLister = await listerFactory(candidate)
        }
        if let counterFactory = remoteModelCounterFactory {
            deps.remoteModelCounter = await counterFactory(candidate)
        }
        return deps
    }

    /// Publishes the candidate config and dependencies as one step, then
    /// retires the previous MCP proxy and starts the replacement.
    private func publish(candidate: ServerConfig, deps: RebuiltDependencies) async {
        let previousMCPService = mcpService
        config = candidate
        configBox.update(candidate)
        modelService = deps.modelService
        mcpService = deps.mcpService
        mcpServiceBox.update(deps.mcpService)
        localModelLister = deps.localModelLister
        diagnosticModelLister = deps.diagnosticModelLister
        remoteModelLister = deps.remoteModelLister
        remoteProviderLister = deps.remoteProviderLister
        remoteModelCounter = deps.remoteModelCounter

        if let previousMCPService, !Self.isSameMCPService(previousMCPService, deps.mcpService) {
            await previousMCPService.stopProxyServer()
        }
        if let rebuilt = deps.mcpService, !Self.isSameMCPService(previousMCPService, rebuilt) {
            do {
                try await rebuilt.startProxyServer()
            } catch {
                print("Failed to start MCP proxy server: \(error)")
            }
        }
    }

    public func applyConfig(_ newConfig: ServerConfig) async throws -> ServerConfig {
        let candidate = effectiveCandidate(from: newConfig)
        let deps = await rebuiltDependencies(for: candidate)
        try persist(candidate)
        await publish(candidate: candidate, deps: deps)
        return candidate
    }

    /// Loads the configuration from disk and applies it live without writing
    /// anything back. This is the single reload operation shared by SIGHUP and
    /// `POST /v1/reload`: disk is authoritative, the in-memory snapshot is
    /// never persisted over it.
    public func reloadFromDisk() async throws {
        guard let diskConfig = diskLoader?() else {
            throw ServerError.reloadFailed("config on disk is missing or malformed")
        }
        let candidate = effectiveCandidate(from: diskConfig)
        let deps = await rebuiltDependencies(for: candidate)
        await publish(candidate: candidate, deps: deps)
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
                        // The route closes the listener first; the shutdown
                        // response flushes on the live connection, and process
                        // termination happens only after that flush completes.
                        let shutdownHandler: @Sendable () async -> Void = { [weak server = self] in
                            guard let server else { return }
                            await server.beginShutdown()
                        }
                        let reloadHandler: @Sendable () async throws -> Void = { [weak server = self] in
                            guard let server else { return }
                            try await server.reloadFromDisk()
                        }
                        let capturedBox = configBox
                        let capturedMCP = mcpServiceBox
                        let capturedTerminator = processTerminator
                        let configProvider: @Sendable () -> ServerConfig = {
                            capturedBox.config
                        }
                        let mcpServiceProvider: @Sendable () -> (any MCPService)? = {
                            capturedMCP.service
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
                                    reloadHandler: reloadHandler,
                                    processTerminator: capturedTerminator,
                                    localModelLister: deps.localModelLister,
                                    diagnosticModelLister: deps.diagnosticModelLister,
                                    remoteModelLister: deps.remoteModelLister,
                                    remoteProviderLister: deps.remoteProviderLister,
                                    remoteModelCounter: deps.remoteModelCounter,
                                    configProvider: configProvider,
                                    diskLoader: self.diskLoader,
                                    mcpServiceProvider: mcpServiceProvider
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
        configBox.update(config)
        return boundPort
    }

    /// Closes the listening socket so no new connections are accepted while
    /// existing connections — including the one awaiting its shutdown
    /// response — stay alive. Full teardown happens in `stop()` or, in
    /// production, at the process boundary after the response has flushed.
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
    case reloadFailed(String)
}

public protocol TaggedModelService: ModelService {
    var tag: String { get }
}
