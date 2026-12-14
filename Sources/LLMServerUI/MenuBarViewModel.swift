import AppKit
import Combine
import Foundation
import LLMServerModels

@MainActor
public final class MenuBarViewModel: ObservableObject {
    @Published public internal(set) var config: ServerConfig
    @Published public internal(set) var launchState: AppLaunchState
    @Published public internal(set) var launchAtLoginEnabled: Bool
    @Published public internal(set) var isBusy = false
    @Published public internal(set) var endpointReachable = false
    @Published public internal(set) var providerState: ServiceIndicatorState = .unavailable
    @Published public internal(set) var mcpState: ServiceIndicatorState = .unavailable
    @Published public internal(set) var providerDiagnostics: [ProviderDiagnostic] = []
    @Published public internal(set) var mcpDiagnostics: [MCPServerDiagnostic] = []
    @Published public internal(set) var cacheStats = PrefixCacheStats()
    @Published public internal(set) var localRuntimeDiagnostics: LocalRuntimeDiagnostics?
    @Published public internal(set) var memoryDiagnostics: MemoryDiagnostics?
    @Published public internal(set) var modelDiagnostics: ModelsDiagnostics?
    @Published public internal(set) var benchmarkDiagnostics: BenchmarkDiagnostics = .noResult
    @Published public internal(set) var discoveredLocalModels: [LocalModelInfo] = []
    @Published public internal(set) var discoveredRemoteModels: [LocalModelInfo] = []
    @Published public internal(set) var localModelCount = 0
    @Published public internal(set) var remoteModelCount = 0
    @Published public internal(set) var loadingRemoteProviders: Set<String> = []
    @Published public internal(set) var requestLog: [RequestLogEntry] = []
    @Published public internal(set) var inferenceLog: [RequestLogEntry] = []
    @Published public internal(set) var lastDiagnosticsRefreshDate: Date?
    @Published public var lastError: String?
    @Published public var showingAbout = false
    @Published public var editableConfig: ServerConfig

    let store: any AppStateStore
    let quitAction: () -> Void
    let stopServerAction: (() -> Void)?
    let quitMenuBarAction: (() -> Void)?
    let quitAllAction: (() -> Void)?
    let diagnosticsProvider: @Sendable (ServerConfig) async -> RuntimeDiagnostics
    let mcpDiagnosticsFetcher: @Sendable (ServerConfig, Bool) async -> [MCPServerDiagnostic]
    let configMutator: (@Sendable (ServerConfig) async throws -> ServerConfig)?
    let launchAtLoginToggle: (@Sendable (Bool) async throws -> Void)?
    let serverModelsFetcher: @Sendable (ServerConfig) async -> [LocalModelInfo]?
    let providerModelsFetcher: @Sendable (ServerConfig, String) async -> [LocalModelInfo]
    let healthProbe: @Sendable (ServerConfig) async -> Bool
    let logPageLoader: @Sendable (URL, ServerConfig) async throws -> RequestLogResponse

    var diagnosticsTask: Task<Void, Never>?
    var pollingTask: Task<Void, Never>?
    var healthPollingTask: Task<Void, Never>?
    var insightsPollingTask: Task<Void, Never>?
    var scanTask: Task<Void, Never>?
    var mcpWarmupState: MCPWarmupState = .unwarmed(generation: 0)
    var statusPanelWantsPolling = false
    var settingsWantsPolling = false
    var insightsWantsPolling = false
    var healthWantsPolling = false
    var pollingInterval: Duration = .seconds(10)
    var healthPollingInterval: Duration = .seconds(30)
    var insightsPollingInterval: Duration = .seconds(5)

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
            await ServerAPIClient.fetchModels(config: config, path: "/v1/models/local", timeout: 30)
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

    public func setBusy(_ value: Bool) {
        isBusy = value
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

    deinit {
        diagnosticsTask?.cancel()
        pollingTask?.cancel()
        healthPollingTask?.cancel()
        insightsPollingTask?.cancel()
        scanTask?.cancel()
    }
}
