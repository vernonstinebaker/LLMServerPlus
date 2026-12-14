import Foundation
import LLMServerModels
import os.log

public extension MenuBarViewModel {
    func refreshDiagnostics(includeModels: Bool = false) async {
        reloadPersistedConfig()
        async let modelCountsTask = ServerAPIClient.loadModelCounts(config: config)
        let diagnostics: RuntimeDiagnostics = if includeModels {
            await ServerAPIClient.loadRuntimeDiagnostics(config: config, includeModels: true)
        } else {
            await diagnosticsProvider(config)
        }
        let modelCounts = await modelCountsTask
        applyEndpointReachability(diagnostics.endpointReachable)
        providerState = diagnostics.providerState
        providerDiagnostics = diagnostics.providerDetails
        cacheStats = diagnostics.cacheStats
        localRuntimeDiagnostics = diagnostics.localRuntime
        memoryDiagnostics = diagnostics.memory
        modelDiagnostics = diagnostics.models
        benchmarkDiagnostics = diagnostics.benchmarks
        localModelCount = modelCounts.local
        remoteModelCount = modelCounts.remote
        lastDiagnosticsRefreshDate = Date()
    }

    func refreshModelCounts() async {
        reloadPersistedConfig()
        let counts = await ServerAPIClient.loadModelCounts(config: config)
        localModelCount = counts.local
        remoteModelCount = counts.remote
    }

    func refreshModelsDiagnostics() async {
        reloadPersistedConfig()
        modelDiagnostics = await ServerAPIClient.loadModelsDiagnostics(config: config)
        lastDiagnosticsRefreshDate = Date()
    }

    func refreshProviderDiagnostics() async {
        reloadPersistedConfig()
        await refreshEndpointReachability()
        guard endpointReachable else {
            providerState = config.providers.isEmpty ? .unavailable : .unhealthy
            providerDiagnostics = config.providers.map {
                ProviderDiagnostic(name: $0.name, state: .unhealthy)
            }
            return
        }
        let pd = await ServerAPIClient.loadProviderDiagnostics(config: config)
        providerState = ServerAPIClient.aggregateProviderState(pd)
        providerDiagnostics = pd
        lastDiagnosticsRefreshDate = Date()
    }

    func refreshMCPDiagnostics(forceConnect: Bool = false) async {
        reloadPersistedConfig()
        let enabledServers = config.mcpServers.filter(\.enabled)
        guard !enabledServers.isEmpty else {
            mcpState = .unavailable
            mcpDiagnostics = []
            mcpWarmupState = .unwarmed(generation: mcpWarmupState.generation)
            lastDiagnosticsRefreshDate = Date()
            return
        }

        if mcpWarmupState.shouldSkipNonForcedRefresh, !forceConnect {
            return
        }

        let shouldConnect = forceConnect || mcpWarmupState.shouldConnectOnNonForcedRefresh
        let generation = mcpWarmupState.nextGeneration()
        mcpWarmupState = shouldConnect ? .warming(generation: generation) : .warmed(generation: generation)

        let md = await mcpDiagnosticsFetcher(config, shouldConnect)
        guard generation == mcpWarmupState.generation else { return }

        let merged = MCPDiagnosticsAggregation.mergePreservingTools(
            previous: mcpDiagnostics,
            incoming: md
        )
        mcpState = MCPDiagnosticsAggregation.aggregateState(merged)
        mcpDiagnostics = merged
        let needsCatalogWarmup = merged.contains { $0.connected && $0.toolCount > 0 && $0.tools.isEmpty }
        if needsCatalogWarmup {
            mcpWarmupState = .unwarmed(generation: generation)
        } else if shouldConnect {
            mcpWarmupState = .warmed(generation: generation)
        }
        lastDiagnosticsRefreshDate = Date()
    }

    func refreshEndpointReachability() async {
        let reachable = await healthProbe(config)
        applyEndpointReachability(reachable)
    }

    func scanModels() {
        let snapshot = config
        let directory = snapshot.modelsDirectory
        let localFetcher = serverModelsFetcher
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            guard let self else { return }
            async let localTask: Void = fetchLocalModels(
                snapshot: snapshot,
                directory: directory,
                fetcher: localFetcher
            )
            async let remoteTask: Void = fetchRemoteModelsProgressively(snapshot: snapshot)
            _ = await (localTask, remoteTask)
        }
    }

    func fetchLog() async {
        let pageSize = String(RequestLogResponse.defaultPageSize)
        guard let url = config.localURL(path: "/log", queryItems: [URLQueryItem(name: "limit", value: pageSize)]) else {
            return
        }
        do {
            let response = try await logPageLoader(url, config)
            requestLog = response.entries.reversed()
            if
                let inferenceURL = config.localURL(
                    path: "/log/inference",
                    queryItems: [URLQueryItem(name: "limit", value: pageSize)]
                )
            {
                let inferenceResponse = try? await logPageLoader(inferenceURL, config)
                inferenceLog = inferenceResponse?.entries.reversed()
                    ?? requestLog.filter { $0.model != nil }
            } else {
                inferenceLog = requestLog.filter { $0.model != nil }
            }
        } catch {
            os_log(.error, "MenuBarViewModel: fetchLog failed: %{public}@", error.localizedDescription)
        }
    }

    internal func scheduleDiagnosticsRefresh() {
        diagnosticsTask?.cancel()
        diagnosticsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await refreshDiagnostics()
        }
    }

    internal func reloadPersistedConfig() {
        let previousConfig = config
        guard
            let loadedConfig = try? store.loadConfig(),
            Self.configData(loadedConfig) != Self.configData(previousConfig) else { return }
        config = loadedConfig
        if Self.configData(editableConfig) == Self.configData(previousConfig) {
            editableConfig = loadedConfig
        }
    }

    private func applyEndpointReachability(_ reachable: Bool) {
        let lostServer = endpointReachable && !reachable
        endpointReachable = reachable
        if lostServer {
            mcpWarmupState = .unwarmed(generation: mcpWarmupState.generation)
        }
    }

    private func fetchLocalModels(
        snapshot: ServerConfig,
        directory: String,
        fetcher: @Sendable (ServerConfig) async -> [LocalModelInfo]?
    ) async {
        if let serverLocal = await fetcher(snapshot) {
            discoveredLocalModels = serverLocal
            localModelCount = serverLocal.count
            return
        }
        discoveredLocalModels = await Task.detached {
            LocalModelListing().listingEntries(at: directory).map { entry in
                LocalModelInfo(id: entry.id, name: entry.name, path: entry.path, sizeBytes: entry.sizeBytes)
            }
        }.value
        localModelCount = discoveredLocalModels.count
    }

    private func fetchRemoteModelsProgressively(snapshot: ServerConfig) async {
        let providers = snapshot.providers.filter(\.enabled)
        discoveredRemoteModels = []
        loadingRemoteProviders = Set(providers.map(\.name))
        guard !providers.isEmpty else {
            loadingRemoteProviders = []
            return
        }

        let providerFetcher = providerModelsFetcher
        await withTaskGroup(of: (String, [LocalModelInfo]).self) { group in
            for provider in providers {
                let name = provider.name
                group.addTask {
                    await (name, providerFetcher(snapshot, name))
                }
            }

            for await (providerName, models) in group {
                guard !Task.isCancelled else { return }
                loadingRemoteProviders.remove(providerName)
                discoveredRemoteModels.append(contentsOf: models)
                discoveredRemoteModels.sort { $0.id < $1.id }
            }
        }
        loadingRemoteProviders = []
        remoteModelCount = discoveredRemoteModels.count
    }

    private nonisolated static func configData(_ config: ServerConfig) -> Data? {
        try? JSONCoding.encode(config)
    }
}
