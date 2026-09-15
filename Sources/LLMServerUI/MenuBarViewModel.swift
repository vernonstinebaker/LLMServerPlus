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
    private var scanTask: Task<Void, Never>?
    private var mcpDiagnosticsWarmed = false
    private var mcpConnectInFlight = false
    private var mcpRefreshGeneration = 0
    private var statusPanelWantsPolling = false
    private var settingsWantsPolling = false
    private var pollingInterval: Duration = .seconds(10)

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
        mcpDiagnosticsFetcher: (@Sendable (ServerConfig, Bool) async -> [MCPServerDiagnostic])? = nil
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
            await MenuBarViewModel.loadMCPDiagnostics(config: config, connect: connect)
        }
        self.serverModelsFetcher = serverModelsFetcher ?? { config in
            await MenuBarViewModel.fetchModelsFromServer(
                config: config,
                path: "/v1/models/local",
                timeout: 30
            )
        }
        self.providerModelsFetcher = providerModelsFetcher ?? { config, providerName in
            await Self.fetchProviderModelsFromServer(config: config, providerName: providerName) ?? []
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
        async let modelCountsTask = Self.loadModelCounts(config: config)
        let diagnostics: RuntimeDiagnostics = if includeModels {
            await Self.loadRuntimeDiagnostics(config: config, includeModels: true)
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
        let counts = await Self.loadModelCounts(config: config)
        localModelCount = counts.local
        remoteModelCount = counts.remote
    }

    public func refreshModelsDiagnostics() async {
        reloadPersistedConfig()
        modelDiagnostics = await Self.loadModelsDiagnostics(config: config)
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
        let pd = await Self.loadProviderDiagnostics(config: config)
        providerState = Self.aggregateProviderState(pd)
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
        lastDiagnosticsRefreshDate = Date()
    }

    public func refreshEndpointReachability() async {
        guard let url = config.localURL(path: "/health") else {
            endpointReachable = false
            return
        }
        var request = config.authorizedRequest(url: url, timeoutInterval: 1.5)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            applyEndpointReachability((response as? HTTPURLResponse)?.statusCode == 200)
        } catch {
            applyEndpointReachability(false)
        }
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
            let response = try await Self.fetchLogResponse(from: url, config: config)
            requestLog = response.entries.reversed()
            if
                let inferenceURL = config.localURL(
                    path: "/log/inference",
                    queryItems: [URLQueryItem(name: "limit", value: pageSize)]
                ),
                let inferenceResponse = try? await Self.fetchLogResponse(from: inferenceURL, config: config)
            {
                inferenceLog = inferenceResponse.entries.reversed()
            } else {
                inferenceLog = requestLog.filter { $0.model != nil }
            }
        } catch {
            os_log(.error, "MenuBarViewModel: fetchLog failed: %{public}@", error.localizedDescription)
        }
    }

    private static func fetchLogResponse(from url: URL, config: ServerConfig) async throws -> RequestLogResponse {
        let request = config.authorizedRequest(url: url, timeoutInterval: 3)
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONCoding.decode(RequestLogResponse.self, from: data)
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
        guard let url = config.localURL(path: "/v1/models/unload") else {
            lastError = "Invalid server URL"
            return
        }
        let request = config.authorizedRequest(url: url, method: "POST", timeoutInterval: 30)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                lastError = "Invalid server response"
                return
            }
            switch http.statusCode {
            case 200:
                if let result = try? JSONCoding.decode(ModelUnloadResponse.self, from: data) {
                    let count = result.unloaded.count
                    if count == 0 {
                        lastError = nil
                    }
                }
                await refreshDiagnostics()
            case 409:
                lastError = "Cannot unload models while inference is active"
            default:
                lastError = "Failed to unload cached models (HTTP \(http.statusCode))"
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

    private func scheduleDiagnosticsRefresh() {
        diagnosticsTask?.cancel()
        diagnosticsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await refreshDiagnostics()
        }
    }

    private func reloadPersistedConfig() {
        let previousConfig = config
        guard let loadedConfig = try? store.loadConfig() else { return }
        guard Self.configData(loadedConfig) != Self.configData(previousConfig) else { return }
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
        scanTask?.cancel()
    }

    private nonisolated static func fetchProviderModelsFromServer(
        config: ServerConfig,
        providerName: String
    ) async -> [LocalModelInfo]? {
        await fetchModelsFromServer(
            config: config,
            path: "/v1/providers/\(providerName)/models",
            timeout: 30
        )
    }

    private nonisolated static func fetchModelsFromServer(
        config: ServerConfig,
        path: String,
        timeout: TimeInterval
    ) async -> [LocalModelInfo]? {
        guard let url = config.localURL(path: path) else { return nil }
        let request = config.authorizedRequest(url: url, timeoutInterval: timeout)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            let models = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: data)
            return models.data.map { model in
                LocalModelInfo(id: model.id, name: model.id, path: "", sizeBytes: 0)
            }
        } catch {
            return nil
        }
    }

    public nonisolated static func loadRuntimeDiagnostics(
        config: ServerConfig,
        includeModels: Bool = false,
        includeMCP: Bool = false
    ) async -> RuntimeDiagnostics {
        guard let healthURL = config.localURL(path: "/health") else {
            return RuntimeDiagnostics(
                endpointReachable: false,
                providerState: config.providers.isEmpty ? .unavailable : .unknown,
                mcpState: config.mcpServers.contains(where: \.enabled) ? .unknown : .unavailable
            )
        }

        var request = config.authorizedRequest(url: healthURL, timeoutInterval: 1.5)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let endpointReachable: Bool
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            endpointReachable = (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return RuntimeDiagnostics(
                endpointReachable: false,
                providerState: config.providers.isEmpty ? .unavailable : .unhealthy,
                mcpState: config.mcpServers.contains(where: \.enabled) ? .unknown : .unavailable
            )
        }

        async let providerResult = loadProviderDiagnostics(config: config)
        async let mcpResult: [MCPServerDiagnostic] = includeMCP
            ? loadMCPDiagnostics(config: config, connect: false)
            : []
        async let cacheResult = loadCacheStats(config: config)
        async let localRuntimeResult = loadLocalRuntimeDiagnostics(config: config)
        async let memoryResult = loadMemoryDiagnostics(config: config)
        async let modelsResult: ModelsDiagnostics? = includeModels
            ? loadModelsDiagnostics(config: config)
            : nil
        async let benchmarksResult = loadBenchmarkDiagnostics(config: config)
        let (pd, md, cs, runtime, memory, models, benchmarks) = await (
            providerResult,
            mcpResult,
            cacheResult,
            localRuntimeResult,
            memoryResult,
            modelsResult,
            benchmarksResult
        )

        return RuntimeDiagnostics(
            endpointReachable: endpointReachable,
            providerState: aggregateProviderState(pd),
            mcpState: MCPDiagnosticsAggregation.aggregateState(md),
            providerDetails: pd,
            mcpDetails: md,
            cacheStats: cs,
            localRuntime: runtime,
            memory: memory,
            models: models,
            benchmarks: benchmarks
        )
    }

    nonisolated static func loadProviderDiagnostics(config: ServerConfig) async -> [ProviderDiagnostic] {
        guard !config.providers.isEmpty else { return [] }
        guard let url = config.localURL(path: "/providers/health") else {
            return config.providers.map { ProviderDiagnostic(name: $0.name, state: .unhealthy) }
        }

        let request = config.authorizedRequest(url: url, timeoutInterval: 35)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return config.providers
                    .map { ProviderDiagnostic(name: $0.name, state: .unhealthy) }
            }
            let health = try JSONCoding.decode(ProvidersHealthResponse.self, from: data)
            let entriesByName = Dictionary(uniqueKeysWithValues: health.providers.map { ($0.name, $0) })
            return config.providers.map { provider in
                let reachable = entriesByName[provider.name]?.reachable == true
                return ProviderDiagnostic(
                    name: provider.name,
                    state: reachable ? .healthy : .unhealthy
                )
            }
        } catch {
            return config.providers.map { ProviderDiagnostic(name: $0.name, state: .unhealthy) }
        }
    }

    public nonisolated static func loadModelCounts(config: ServerConfig) async -> ModelCounts {
        async let local = loadLocalModelCount(config: config)
        async let remote = loadRemoteModelCount(config: config)
        return await ModelCounts(local: local, remote: remote)
    }

    private nonisolated static func loadLocalModelCount(config: ServerConfig) async -> Int {
        if let url = config.localURL(path: "/models/local/health") {
            let request = config.authorizedRequest(url: url, timeoutInterval: 5)
            if
                let (data, response) = try? await URLSession.shared.data(for: request),
                (response as? HTTPURLResponse)?.statusCode == 200,
                let health = try? JSONCoding.decode(LocalModelsHealthResponse.self, from: data)
            {
                return health.modelCount
            }
        }
        return await Task.detached {
            LocalModelListing().countModels(at: config.modelsDirectory)
        }.value
    }

    private nonisolated static func loadRemoteModelCount(config: ServerConfig) async -> Int {
        guard config.providers.contains(where: \.enabled) else { return 0 }
        guard let url = config.localURL(path: "/models/remote/health") else { return 0 }
        let request = config.authorizedRequest(url: url, timeoutInterval: 10)
        guard
            let (data, response) = try? await URLSession.shared.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200,
            let health = try? JSONCoding.decode(RemoteModelsHealthResponse.self, from: data) else
        {
            return 0
        }
        return health.modelCount
    }

    nonisolated static func loadMCPDiagnostics(
        config: ServerConfig,
        connect: Bool = false
    ) async -> [MCPServerDiagnostic] {
        let servers = config.mcpServers.filter(\.enabled)
        guard !servers.isEmpty else { return [] }
        if connect {
            return await loadConnectedMCPDiagnostics(config: config, servers: servers)
        }
        return await loadCachedMCPDiagnostics(config: config, servers: servers)
    }

    private nonisolated static func loadConnectedMCPDiagnostics(
        config: ServerConfig,
        servers: [MCPServerConfig]
    ) async -> [MCPServerDiagnostic] {
        guard let url = config.localURL(path: "/mcp/tools") else {
            return servers.map {
                MCPServerDiagnostic(name: $0.name, connected: false, toolCount: 0)
            }
        }

        let request = config.authorizedRequest(url: url, timeoutInterval: 60)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return await loadCachedMCPDiagnostics(config: config, servers: servers)
            }
            let toolsResponse = try JSONCoding.decode(MCPToolsResponse.self, from: data)
            let summariesByName = Dictionary(uniqueKeysWithValues: toolsResponse.servers.map { ($0.name, $0) })
            return servers.map { server in
                if let summary = summariesByName[server.name] {
                    return MCPServerDiagnostic(summary: summary)
                }
                return MCPServerDiagnostic(name: server.name, connected: false, toolCount: 0)
            }
        } catch {
            return await loadCachedMCPDiagnostics(config: config, servers: servers)
        }
    }

    private nonisolated static func loadCachedMCPDiagnostics(
        config: ServerConfig,
        servers: [MCPServerConfig]
    ) async -> [MCPServerDiagnostic] {
        await withTaskGroup(of: MCPServerDiagnostic.self) { group in
            for server in servers {
                group.addTask {
                    guard let url = config.localURL(path: "/mcp/servers/\(server.name)/health") else {
                        return MCPServerDiagnostic(
                            name: server.name,
                            connected: false,
                            toolCount: 0
                        )
                    }
                    let request = config.authorizedRequest(url: url, timeoutInterval: 4)
                    do {
                        let (data, response) = try await URLSession.shared.data(for: request)
                        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                            return MCPServerDiagnostic(
                                name: server.name,
                                connected: false,
                                toolCount: 0
                            )
                        }
                        let summary = try JSONCoding.decode(MCPServerSummary.self, from: data)
                        return MCPServerDiagnostic(summary: summary)
                    } catch {
                        return MCPServerDiagnostic(name: server.name, connected: false, toolCount: 0)
                    }
                }
            }
            var results: [MCPServerDiagnostic] = []
            for await result in group {
                results.append(result)
            }
            let order = Dictionary(uniqueKeysWithValues: servers.enumerated().map {
                ($0.element.name, $0.offset)
            })
            return results.sorted { (order[$0.name] ?? 0) < (order[$1.name] ?? 0) }
        }
    }

    nonisolated static func loadCacheStats(config: ServerConfig) async -> PrefixCacheStats {
        guard let url = config.localURL(path: "/v1/diagnostics/cache") else {
            return PrefixCacheStats()
        }
        let request = config.authorizedRequest(url: url, timeoutInterval: 3)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return PrefixCacheStats() }
            return try JSONCoding.decode(PrefixCacheStats.self, from: data)
        } catch {
            return PrefixCacheStats()
        }
    }

    private nonisolated static func loadLocalRuntimeDiagnostics(config: ServerConfig) async
        -> LocalRuntimeDiagnostics?
    {
        await loadDiagnostics(config: config, path: "/v1/diagnostics/runtime")
    }

    private nonisolated static func loadMemoryDiagnostics(config: ServerConfig) async -> MemoryDiagnostics? {
        await loadDiagnostics(config: config, path: "/v1/diagnostics/memory")
    }

    private nonisolated static func loadModelsDiagnostics(config: ServerConfig) async -> ModelsDiagnostics? {
        await loadDiagnostics(config: config, path: "/v1/diagnostics/models")
    }

    private nonisolated static func loadBenchmarkDiagnostics(config: ServerConfig) async -> BenchmarkDiagnostics {
        await loadDiagnostics(config: config, path: "/v1/diagnostics/benchmarks")
            ?? .init(
                status: .unavailable,
                message: "Benchmark diagnostics endpoint is unavailable."
            )
    }

    private nonisolated static func loadDiagnostics<T: Decodable>(config: ServerConfig, path: String) async -> T? {
        guard let url = config.localURL(path: path) else { return nil }
        let request = config.authorizedRequest(url: url, timeoutInterval: 3)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try JSONCoding.decode(T.self, from: data)
        } catch {
            return nil
        }
    }

    private nonisolated static func aggregateProviderState(_ diagnostics: [ProviderDiagnostic])
        -> ServiceIndicatorState
    {
        if diagnostics.isEmpty {
            return .unavailable
        }
        if diagnostics.allSatisfy({ $0.state == .healthy }) {
            return .healthy
        }
        if diagnostics.contains(where: { $0.state == .healthy }) {
            return .degraded
        }
        return .unhealthy
    }

    private nonisolated static func configData(_ config: ServerConfig) -> Data? {
        try? JSONCoding.encode(config)
    }
}
