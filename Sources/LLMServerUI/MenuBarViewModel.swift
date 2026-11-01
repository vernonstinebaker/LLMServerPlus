import AppKit
import Combine
import Foundation
import LLMServerModels
import ModelListing
import os.log

@MainActor
public final class MenuBarViewModel: ObservableObject {
    @Published public private(set) var config: ServerConfig
    @Published public private(set) var launchState: AppLaunchState
    @Published public private(set) var launchAtLoginEnabled: Bool
    @Published public private(set) var isBusy = false
    @Published public private(set) var endpointReachable = false
    @Published public private(set) var providerState: ServiceIndicatorState = .unavailable
    @Published public private(set) var mcpState: ServiceIndicatorState = .unavailable
    @Published public private(set) var providerDiagnostics: [ProviderDiagnostic] = []
    @Published public private(set) var mcpDiagnostics: [MCPServerDiagnostic] = []
    @Published public private(set) var cacheStats = PrefixCacheStats()
    @Published public private(set) var localRuntimeDiagnostics: LocalRuntimeDiagnostics?
    @Published public private(set) var memoryDiagnostics: MemoryDiagnostics?
    @Published public private(set) var modelDiagnostics: ModelsDiagnostics?
    @Published public private(set) var benchmarkDiagnostics: BenchmarkDiagnostics = .noResult
    @Published public private(set) var discoveredLocalModels: [LocalModelInfo] = []
    @Published public private(set) var discoveredRemoteModels: [LocalModelInfo] = []
    @Published public private(set) var localModelCount = 0
    @Published public private(set) var remoteModelCount = 0
    @Published public private(set) var loadingRemoteProviders: Set<String> = []
    @Published public private(set) var requestLog: [RequestLogEntry] = []
    @Published public private(set) var inferenceLog: [RequestLogEntry] = []
    @Published public private(set) var lastDiagnosticsRefreshDate: Date?
    @Published public var lastError: String?
    @Published public var showingAbout = false
    @Published public var editableConfig: ServerConfig
    private let store: any AppStateStore
    private let quitAction: () -> Void
    private let stopServerAction: (() -> Void)?
    private let quitMenuBarAction: (() -> Void)?
    private let quitAllAction: (() -> Void)?
    private let diagnosticsProvider: @Sendable (ServerConfig) async -> RuntimeDiagnostics
    private let mcpDiagnosticsFetcher: @Sendable (ServerConfig, Bool) async -> [MCPServerDiagnostic]
    private let configMutator: (@Sendable (ServerConfig) async throws -> ServerConfig)?
    private let launchAtLoginToggle: (@Sendable (Bool) async throws -> Void)?
    private let serverModelsFetcher: @Sendable (ServerConfig) async -> [LocalModelInfo]?
    private let providerModelsFetcher: @Sendable (ServerConfig, String) async -> [LocalModelInfo]
    private var diagnosticsTask: Task<Void, Never>?
    private var pollingTask: Task<Void, Never>?
    private var healthPollingTask: Task<Void, Never>?
    private var insightsPollingTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var mcpDiagnosticsWarmed = false
    private var mcpConnectInFlight = false
    private var mcpRefreshGeneration = 0
    private var statusPanelWantsPolling = false
    private var settingsWantsPolling = false
    private var insightsWantsPolling = false
    private var healthWantsPolling = false
    private var pollingInterval: Duration = .seconds(10)
    private var healthPollingInterval: Duration = .seconds(30)
    private var insightsPollingInterval: Duration = .seconds(5)
    private let healthProbe: @Sendable (ServerConfig) async -> Bool
    private let logPageLoader: @Sendable (URL, ServerConfig) async throws -> RequestLogResponse

    public init(
        store: any AppStateStore = FileAppStateStore(),
        quitAction: @escaping () -> Void,
        stopServerAction: (() -> Void)? = nil,
        quitMenuBarAction: (() -> Void)? = nil,
        quitAllAction: (() -> Void)? = nil,
        diagnosticsProvider: @escaping @Sendable (ServerConfig) async -> RuntimeDiagnostics,
        configMutator: (@Sendable (ServerConfig) async throws -> ServerConfig)? = nil,
        launchAtLoginToggle: (@Sendable (Bool) async throws -> Void)? = nil,
        serverModelsFetcher: (@Sendable (ServerConfig) async -> [LocalModelInfo]?)? = nil,
        providerModelsFetcher: (@Sendable (ServerConfig, String) async -> [LocalModelInfo])? = nil,
        mcpDiagnosticsFetcher: (@Sendable (ServerConfig, Bool) async -> [MCPServerDiagnostic])? = nil,
        healthProbe: (@Sendable (ServerConfig) async -> Bool)? = nil,
        logPageLoader: (@Sendable (URL, ServerConfig) async throws -> RequestLogResponse)? = nil
    ) {
        self.store = store
        self.quitAction = quitAction
        self.stopServerAction = stopServerAction
        self.quitMenuBarAction = quitMenuBarAction
        self.quitAllAction = quitAllAction
        self.diagnosticsProvider = diagnosticsProvider
        self.configMutator = configMutator
        self.launchAtLoginToggle = launchAtLoginToggle
        self.mcpDiagnosticsFetcher = mcpDiagnosticsFetcher ?? { config, connect in
            await ServerAPIClient.loadMCPDiagnostics(config: config, connect: connect)
        }
        self.serverModelsFetcher = serverModelsFetcher ?? { config in
            await ServerAPIClient.fetchModels(
                config: config,
                path: "/v1/models/local",
                timeout: 30
            )
        }
        self.providerModelsFetcher = providerModelsFetcher ?? { config, providerName in
            await ServerAPIClient.fetchProviderModels(config: config, providerName: providerName) ?? []
        }
        self.healthProbe = healthProbe ?? { config in
            await ServerAPIClient.isEndpointReachable(config: config)
        }
        self.logPageLoader = logPageLoader ?? { url, config in
            try await ServerAPIClient.fetchLogResponse(from: url, config: config)
        }

        let initialConfig = (try? store.loadConfig()) ?? ServerConfig()
        let initialLaunchState = (try? store.loadLaunchState()) ?? AppLaunchState()
        config = initialConfig
        launchState = initialLaunchState
        launchAtLoginEnabled = initialLaunchState.launchAtLogin
        editableConfig = initialConfig
    }

    public var isServerAvailable: Bool {
        endpointReachable
    }

    public var canToggleServer: Bool {
        !isBusy
    }

    public var canUnloadCachedModels: Bool {
        guard isServerAvailable, !isBusy else { return false }
        guard let queueStatus = localRuntimeDiagnostics?.queueStatus else { return true }
        return queueStatus.activeSlots == 0 && queueStatus.queueDepth == 0
    }

    public var needsOnboarding: Bool {
        !launchState.hasCompletedOnboarding
    }

    public var effectiveProviderState: ServiceIndicatorState {
        config.providers.isEmpty ? .unavailable : (providerState == .unavailable ? .unknown : providerState)
    }

    public var effectiveMCPState: ServiceIndicatorState {
        config.mcpServers.isEmpty ? .unavailable : (mcpState == .unavailable ? .unknown : mcpState)
    }

    public var endpointText: String {
        "\(config.localHost):\(config.port)"
    }

    public var mcpConnectionEndpoint: String {
        "http://\(endpointText)/mcp"
    }

    public func refreshDiagnostics(includeModels: Bool = false) async {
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

    public func refreshModelCounts() async {
        reloadPersistedConfig()
        let counts = await ServerAPIClient.loadModelCounts(config: config)
        localModelCount = counts.local
        remoteModelCount = counts.remote
    }

    public func refreshModelsDiagnostics() async {
        reloadPersistedConfig()
        modelDiagnostics = await ServerAPIClient.loadModelsDiagnostics(config: config)
        lastDiagnosticsRefreshDate = Date()
    }

    public func refreshProviderDiagnostics() async {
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

    public func refreshMCPDiagnostics(forceConnect: Bool = false) async {
        reloadPersistedConfig()
        let enabledServers = config.mcpServers.filter(\.enabled)
        guard !enabledServers.isEmpty else {
            mcpState = .unavailable
            mcpDiagnostics = []
            mcpDiagnosticsWarmed = false
            mcpConnectInFlight = false
            lastDiagnosticsRefreshDate = Date()
            return
        }

        let shouldConnect = forceConnect || !mcpDiagnosticsWarmed
        if mcpConnectInFlight, !forceConnect {
            return
        }

        mcpRefreshGeneration += 1
        let generation = mcpRefreshGeneration
        if shouldConnect {
            mcpConnectInFlight = true
        }
        let md = await mcpDiagnosticsFetcher(config, shouldConnect)
        if shouldConnect, generation == mcpRefreshGeneration {
            mcpConnectInFlight = false
            mcpDiagnosticsWarmed = true
        }
        guard generation == mcpRefreshGeneration else { return }

        let merged = MCPDiagnosticsAggregation.mergePreservingTools(
            previous: mcpDiagnostics,
            incoming: md
        )
        mcpState = MCPDiagnosticsAggregation.aggregateState(merged)
        mcpDiagnostics = merged
        // A connected server that reports a tool count but no catalog (the
        // cheap health poll can land after a server restart has cleared the
        // previous catalog) must not leave a dead disclosure until the tab is
        // re-entered: re-warm so the next refresh fetches /mcp/tools again.
        if merged.contains(where: { $0.connected && $0.toolCount > 0 && $0.tools.isEmpty }) {
            mcpDiagnosticsWarmed = false
        }
        lastDiagnosticsRefreshDate = Date()
    }

    public func refreshEndpointReachability() async {
        let reachable = await healthProbe(config)
        applyEndpointReachability(reachable)
    }

    private func applyEndpointReachability(_ reachable: Bool) {
        let lostServer = endpointReachable && !reachable
        endpointReachable = reachable
        if lostServer {
            mcpDiagnosticsWarmed = false
            mcpConnectInFlight = false
        }
    }

    public func setBusy(_ value: Bool) {
        isBusy = value
    }

    public func scanModels() {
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
                LocalModelInfo(
                    id: entry.id,
                    name: entry.name,
                    path: entry.path,
                    sizeBytes: entry.sizeBytes
                )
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
                    let models = await providerFetcher(snapshot, name)
                    return (name, models)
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

    public func fetchLog() async {
        let pageSize = String(RequestLogResponse.defaultPageSize)
        guard let url = config.localURL(path: "/log", queryItems: [URLQueryItem(name: "limit", value: pageSize)]) else { return }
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

    public func resetToDefaults() throws {
        let defaults = ServerConfig(modelsDirectory: config.modelsDirectory)
        try store.saveConfig(defaults)
        config = defaults
        editableConfig = defaults
        lastError = nil
    }

    public func openConfigInFinder() {
        let path = store.configFilePath
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().path
        NSWorkspace.shared.selectFile(
            FileManager.default.fileExists(atPath: path) ? path : nil,
            inFileViewerRootedAtPath: dir
        )
    }

    public func completeOnboarding(modelsDirectory: String, port: String, expose: Bool) async throws {
        editableConfig = editableConfig.with(
            port: Int(port),
            modelsDirectory: (modelsDirectory as NSString).expandingTildeInPath,
            listenHost: expose ? "0.0.0.0" : "127.0.0.1"
        )
        try await saveSettings()
        launchState.hasCompletedOnboarding = true
        try store.saveLaunchState(launchState)
    }

    public func saveSettings() async throws {
        guard (1 ... 65535).contains(editableConfig.port) else {
            throw MenuBarViewModelError.invalidPort
        }

        let listenHost = editableConfig.listenHost.isEmpty ? "127.0.0.1" : editableConfig.listenHost
        let expandedModelsDir = (editableConfig.modelsDirectory as NSString).expandingTildeInPath
        let updated = editableConfig.with(
            modelsDirectory: expandedModelsDir,
            listenHost: listenHost
        )
        try updated.validateDiskCacheConfiguration()
        let result = try await applyMutation(updated)
        config = result
        editableConfig = result
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    public func upsertProvider(
        editingName: String? = nil,
        name: String,
        baseURL: String,
        apiKey: String,
        env: [String: String],
        headers: [String: String] = [:],
        enabled: Bool
    ) async throws {
        guard !name.isEmpty, !baseURL.isEmpty else {
            throw MenuBarViewModelError.invalidProvider
        }
        let filteredEnv = env.filter { !$0.key.isEmpty }
        // Redacted server responses omit stored secrets, so an edit of an
        // existing provider may legitimately send empty credential fields —
        // the server preserves them. Only a brand-new provider requires one.
        let existingProvider = config.providers.first { $0.name == (editingName ?? name) }
        let editingStoredSecretProvider = existingProvider?.hasInlineAPIKey == true
            || existingProvider?.hasStoredEnvValue == true
            || existingProvider?.apiKeyEnvironmentVariable != nil
        guard
            !apiKey.isEmpty || !filteredEnv.isEmpty || editingStoredSecretProvider else
        {
            throw MenuBarViewModelError.invalidProviderKey
        }
        var providers = config.providers.filter { $0.name != (editingName ?? name) }
        providers.append(RemoteProviderConfig(
            name: name,
            baseURL: baseURL,
            apiKey: apiKey.isEmpty ? nil : apiKey,
            env: filteredEnv,
            headers: headers.filter { !$0.key.isEmpty },
            enabled: enabled
        ))
        let updated = config.with(providers: providers)
        let result = try await applyMutation(updated)
        config = result
        editableConfig = result
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    public func moveProvider(fromOffsets: IndexSet, toOffset: Int) {
        var providers = config.providers
        providers.move(fromOffsets: fromOffsets, toOffset: toOffset)
        let updated = config.with(providers: providers)
        config = updated
        Task {
            do {
                let result = try await applyMutation(updated)
                await MainActor.run {
                    config = result
                    lastError = nil
                    scheduleDiagnosticsRefresh()
                }
            } catch {
                await MainActor.run { lastError = error.localizedDescription }
            }
        }
    }

    public func removeProvider(name: String) async throws {
        let updated = config.with(providers: config.providers.filter { $0.name != name })
        let result = try await applyMutation(updated)
        config = result
        editableConfig = result
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    public func upsertMCPServer(
        editingName: String? = nil,
        name: String,
        transport: MCPServerConfig.Transport,
        command: String,
        arguments: [String],
        url: String,
        toolPrefix: String,
        environment: [String: String],
        headers: [String: String] = [:],
        enabled: Bool
    ) async throws {
        guard !name.isEmpty else {
            throw MenuBarViewModelError.invalidMCPServer
        }
        let server: MCPServerConfig
        let filteredEnv = environment.filter { !$0.key.isEmpty }
        let filteredHeaders = headers.filter { !$0.key.isEmpty }
        switch transport {
        case .stdio:
            guard !command.isEmpty else {
                throw MenuBarViewModelError.invalidMCPServer
            }
            server = MCPServerConfig(
                name: name,
                enabled: enabled,
                transport: .stdio,
                command: (command as NSString).expandingTildeInPath,
                arguments: arguments,
                environment: filteredEnv,
                toolPrefix: toolPrefix.isEmpty ? nil : toolPrefix
            )
        case .streamableHTTP:
            guard !url.isEmpty else {
                throw MenuBarViewModelError.invalidMCPServer
            }
            server = MCPServerConfig(
                name: name,
                enabled: enabled,
                transport: .streamableHTTP,
                environment: filteredEnv,
                url: url,
                headers: filteredHeaders,
                toolPrefix: toolPrefix.isEmpty ? nil : toolPrefix
            )
        }
        var servers = config.mcpServers.filter { $0.name != (editingName ?? name) }
        servers.append(server)
        let updated = config.with(mcpEnabled: true, mcpServers: servers)
        let result = try await applyMutation(updated)
        config = result
        editableConfig = editableConfig.with(mcpEnabled: result.mcpEnabled, mcpServers: result.mcpServers)
        lastError = nil
        mcpDiagnosticsWarmed = false
        await refreshMCPDiagnostics(forceConnect: true)
    }

    public func removeMCPServer(name: String) async throws {
        let servers = config.mcpServers.filter { $0.name != name }
        let updated = config.with(mcpEnabled: !servers.isEmpty && config.mcpEnabled, mcpServers: servers)
        let result = try await applyMutation(updated)
        config = result
        editableConfig = editableConfig.with(mcpEnabled: result.mcpEnabled, mcpServers: result.mcpServers)
        lastError = nil
        mcpDiagnosticsWarmed = false
        await refreshMCPDiagnostics(forceConnect: true)
    }

    public func quit() {
        quitAction()
    }

    public func quitMenuBar() {
        quitMenuBarAction?()
    }

    public func quitAll() {
        quitAllAction?()
    }

    public func stopServer() {
        stopServerAction?()
    }

    public func unloadCachedModels() async {
        guard canUnloadCachedModels else { return }
        isBusy = true
        defer { isBusy = false }
        lastError = nil
        do {
            switch try await ServerAPIClient.unloadCachedModels(config: config) {
            case let .unloaded(result):
                if result?.unloaded.isEmpty != false {
                    lastError = nil
                }
                await refreshDiagnostics()
            case .inferenceActive:
                lastError = "Cannot unload models while inference is active"
            case let .failed(statusCode):
                lastError = "Failed to unload cached models (HTTP \(statusCode))"
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) async {
        if let toggle = launchAtLoginToggle {
            do {
                try await toggle(enabled)
            } catch {
                lastError = error.localizedDescription
                return
            }
        }
        launchState.launchAtLogin = enabled
        launchAtLoginEnabled = enabled
        try? store.saveLaunchState(launchState)
    }

    public func startDiagnosticsPolling(interval: Duration = .seconds(10)) {
        setStatusPanelPolling(true, interval: interval)
    }

    public func stopDiagnosticsPolling() {
        setStatusPanelPolling(false)
    }

    public var isDiagnosticsPolling: Bool {
        pollingTask != nil
    }

    public var isInsightsPolling: Bool {
        insightsPollingTask != nil
    }

    public var isHealthPolling: Bool {
        healthPollingTask != nil
    }

    public func setStatusPanelPolling(_ enabled: Bool, interval: Duration = .seconds(10)) {
        statusPanelWantsPolling = enabled
        if enabled {
            pollingInterval = interval
        }
        updateDiagnosticsPolling()
    }

    public func setSettingsPolling(_ enabled: Bool, interval: Duration = .seconds(10)) {
        settingsWantsPolling = enabled
        if enabled {
            pollingInterval = interval
        }
        updateDiagnosticsPolling()
    }

    public func configureDiagnostics(for tab: SettingsTab) {
        switch tab {
        case .dashboard, .providers, .mcp, .insights:
            setSettingsPolling(true)
        case .server, .models:
            setSettingsPolling(false)
        }
        setInsightsPolling(tab == .insights)
    }

    public func setInsightsPolling(_ enabled: Bool, interval: Duration = .seconds(5)) {
        insightsWantsPolling = enabled
        if enabled {
            insightsPollingInterval = interval
        }
        updateInsightsPolling()
    }

    public func setHealthPolling(_ enabled: Bool, interval: Duration = .seconds(30)) {
        healthWantsPolling = enabled
        if enabled {
            healthPollingInterval = interval
        }
        updateHealthPolling()
    }

    private func updateDiagnosticsPolling() {
        let shouldPoll = statusPanelWantsPolling || settingsWantsPolling
        if shouldPoll {
            if pollingTask == nil {
                startDiagnosticsPollingLoop(interval: pollingInterval)
            }
        } else {
            pollingTask?.cancel()
            pollingTask = nil
        }
    }

    private func startDiagnosticsPollingLoop(interval: Duration) {
        pollingTask?.cancel()
        pollingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await refreshModelCounts()
            if endpointReachable {
                await refreshMCPDiagnostics(forceConnect: false)
            }
            while !Task.isCancelled {
                await refreshModelCounts()
                await refreshProviderDiagnostics()
                if endpointReachable {
                    await refreshMCPDiagnostics(forceConnect: false)
                }
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func updateInsightsPolling() {
        if insightsWantsPolling {
            if insightsPollingTask == nil {
                startInsightsPollingLoop(interval: insightsPollingInterval)
            }
        } else {
            insightsPollingTask?.cancel()
            insightsPollingTask = nil
        }
    }

    private func startInsightsPollingLoop(interval: Duration) {
        insightsPollingTask?.cancel()
        insightsPollingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await fetchLog()
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                await fetchLog()
            }
        }
    }

    private func updateHealthPolling() {
        if healthWantsPolling {
            if healthPollingTask == nil {
                startHealthPollingLoop(interval: healthPollingInterval)
            }
        } else {
            healthPollingTask?.cancel()
            healthPollingTask = nil
        }
    }

    private func startHealthPollingLoop(interval: Duration) {
        healthPollingTask?.cancel()
        healthPollingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await refreshEndpointReachability()
            await refreshDiagnostics()
            if endpointReachable {
                await refreshMCPDiagnostics()
            }
            var tickCount = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                await refreshEndpointReachability()
                tickCount += 1
                if tickCount % 10 == 0 {
                    await refreshProviderDiagnostics()
                }
            }
        }
    }

    private func scheduleDiagnosticsRefresh() {
        diagnosticsTask?.cancel()
        diagnosticsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await refreshDiagnostics()
        }
    }

    private func reloadPersistedConfig() {
        let previousConfig = config
        guard
            let loadedConfig = try? store.loadConfig(),
            Self.configData(loadedConfig) != Self.configData(previousConfig) else { return }
        config = loadedConfig
        if Self.configData(editableConfig) == Self.configData(previousConfig) {
            editableConfig = loadedConfig
        }
    }

    /// One source-of-truth transition: persist, apply live, then publish the
    /// server-confirmed result to both `config` and `editableConfig`. When the
    /// live server rejects the change, disk is rolled back to the previous
    /// configuration and the failure is surfaced — a mutation never looks
    /// successful when it was not.
    private func applyMutation(_ updated: ServerConfig) async throws -> ServerConfig {
        let previous = config
        try store.saveConfig(updated)
        if endpointReachable, let mutator = configMutator {
            do {
                let result = try await mutator(updated)
                try store.saveConfig(result)
                return result
            } catch {
                try? store.saveConfig(previous)
                throw MenuBarViewModelError.mutationFailed(error.localizedDescription)
            }
        }
        return updated
    }

    deinit {
        diagnosticsTask?.cancel()
        pollingTask?.cancel()
        healthPollingTask?.cancel()
        insightsPollingTask?.cancel()
        scanTask?.cancel()
    }

    private nonisolated static func configData(_ config: ServerConfig) -> Data? {
        try? JSONCoding.encode(config)
    }
}
