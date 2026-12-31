import Foundation
import LLMServerModels

public enum LLMServerReloadContext {
    @TaskLocal public static var current: ReloadScope?
}

public actor ReloadScope {
    private var entries: [ObjectIdentifier: any Sendable] = [:]

    public init() {}

    public func value<T: Sendable>(build: @Sendable () async -> T) async -> T {
        let key = ObjectIdentifier(T.self)
        if let existing = entries[key] as? T {
            return existing
        }
        let created = await build()
        entries[key] = created
        return created
    }
}

extension LLMServer {
    struct HandlerDependenciesSnapshot {
        let modelService: any ModelService
        let mcpService: (any MCPService)?
        let config: ServerConfig
        let logStore: RequestLogStore
        let inferenceLogStore: RequestLogStore
        let localModelLister: (@Sendable () async -> [ModelInfo])?
        let diagnosticModelLister: (@Sendable () async -> [ModelInfo])?
        let remoteModelLister: (@Sendable () async -> [ModelInfo])?
        let remoteProviderLister: (@Sendable (String) async -> [ModelInfo])?
        let remoteModelCounter: (@Sendable () async -> Int)?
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
        if let svc = newModelService { modelService = svc }
        if let lister = newRemoteModelLister { remoteModelLister = lister }
        if let lister = newRemoteProviderLister { remoteProviderLister = lister }
        if let counter = newRemoteModelCounter { remoteModelCounter = counter }
        mcpService = newMCPService
        mcpServiceBox.update(newMCPService)

        await replaceMCPProxy(previous: previousMCPService, replacement: newMCPService, logFailures: false)
    }

    func currentHandlerDependencies() -> HandlerDependenciesSnapshot {
        HandlerDependenciesSnapshot(
            modelService: modelService,
            mcpService: mcpService,
            config: config,
            logStore: logStore,
            inferenceLogStore: inferenceLogStore,
            localModelLister: localModelLister,
            diagnosticModelLister: diagnosticModelLister,
            remoteModelLister: remoteModelLister,
            remoteProviderLister: remoteProviderLister,
            remoteModelCounter: remoteModelCounter
        )
    }

    public func applyConfig(_ newConfig: ServerConfig) async throws -> ServerConfig {
        let candidate = effectiveCandidate(from: newConfig)
        let deps = await rebuiltDependencies(for: candidate)
        try persist(candidate)
        await publish(candidate: candidate, deps: deps)
        return candidate
    }

    /// Loads configuration from disk without persisting back. Shared by
    /// SIGHUP and `POST /v1/reload` so disk stays authoritative.
    public func reloadFromDisk() async throws {
        guard let diskConfig = diskLoader?() else {
            throw ServerError.reloadFailed("config on disk is missing or malformed")
        }
        let candidate = effectiveCandidate(from: diskConfig)
        let deps = await rebuiltDependencies(for: candidate)
        await publish(candidate: candidate, deps: deps)
    }

    private func effectiveCandidate(from newConfig: ServerConfig) -> ServerConfig {
        let preservedPort = channel?.localAddress?.port ?? config.port
        let preservedHost = config.listenHost
        return newConfig.with(port: preservedPort).with(listenHost: preservedHost)
    }

    private func rebuiltDependencies(for candidate: ServerConfig) async -> RebuiltDependencies {
        let initialDeps = RebuiltDependencies(
            modelService: modelService,
            mcpService: mcpService,
            localModelLister: localModelLister,
            diagnosticModelLister: diagnosticModelLister,
            remoteModelLister: remoteModelLister,
            remoteProviderLister: remoteProviderLister,
            remoteModelCounter: remoteModelCounter
        )
        let modelFactory = modelServiceFactory
        let mcpFactory = mcpServiceFactory
        let localListerFactory = localModelListerFactory
        let diagnosticListerFactory = diagnosticModelListerFactory
        let remoteListerFactory = remoteModelListerFactory
        let providerListerFactory = remoteProviderListerFactory
        let counterFactory = remoteModelCounterFactory
        let scope = ReloadScope()
        return await LLMServerReloadContext.$current.withValue(scope) {
            var deps = initialDeps
            if let factory = modelFactory { deps.modelService = await factory(candidate) }
            if let factory = mcpFactory { deps.mcpService = await factory(candidate) }
            if let factory = localListerFactory { deps.localModelLister = await factory(candidate) }
            if let factory = diagnosticListerFactory { deps.diagnosticModelLister = await factory(candidate) }
            if let factory = remoteListerFactory { deps.remoteModelLister = await factory(candidate) }
            if let factory = providerListerFactory { deps.remoteProviderLister = await factory(candidate) }
            if let factory = counterFactory { deps.remoteModelCounter = await factory(candidate) }
            return deps
        }
    }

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

        await replaceMCPProxy(previous: previousMCPService, replacement: deps.mcpService, logFailures: true)
    }

    private func replaceMCPProxy(
        previous: (any MCPService)?,
        replacement: (any MCPService)?,
        logFailures: Bool
    ) async {
        guard !Self.isSameMCPService(previous, replacement) else { return }
        if let previous {
            await previous.stopProxyServer()
        }
        guard let replacement else { return }
        do {
            try await replacement.startProxyServer()
        } catch {
            if logFailures {
                print("Failed to start MCP proxy server: \(error)")
            }
        }
    }

    private static func isSameMCPService(
        _ lhs: (any MCPService)?,
        _ rhs: (any MCPService)?
    ) -> Bool {
        guard let lhs, let rhs else { return false }
        return ObjectIdentifier(lhs as AnyObject) == ObjectIdentifier(rhs as AnyObject)
    }
}
