import Combine
import Foundation
import LLMServerCLI
import LLMServerModels
import Providers

public enum ServiceIndicatorState: Equatable, Sendable {
    case unknown
    case healthy
    case unhealthy
    case unavailable

    public var label: String {
        switch self {
        case .unknown: return "Checking"
        case .healthy: return "Healthy"
        case .unhealthy: return "Issue"
        case .unavailable: return "Not Configured"
        }
    }
}

public struct RuntimeDiagnostics: Equatable, Sendable {
    public let endpointReachable: Bool
    public let providerState: ServiceIndicatorState
    public let mcpState: ServiceIndicatorState

    public init(
        endpointReachable: Bool = false,
        providerState: ServiceIndicatorState = .unavailable,
        mcpState: ServiceIndicatorState = .unavailable
    ) {
        self.endpointReachable = endpointReachable
        self.providerState = providerState
        self.mcpState = mcpState
    }
}

@MainActor
public final class MenuBarViewModel: ObservableObject {
    @Published public private(set) var config: ServerConfig
    @Published public private(set) var launchState: AppLaunchState
    @Published public private(set) var serverState: ServerProcessState?
    @Published public private(set) var isBusy = false
    @Published public private(set) var endpointReachable = false
    @Published public private(set) var providerState: ServiceIndicatorState = .unavailable
    @Published public private(set) var mcpState: ServiceIndicatorState = .unavailable
    @Published public var lastError: String?
    @Published public var editablePort: String
    @Published public var editableModelsDirectory: String
    @Published public var editableListenHost: String
    @Published public var editableMCPEnabled: Bool
    @Published public var editableProviderName = ""
    @Published public var editableProviderURL = ""
    @Published public var editableProviderKey = ""
    @Published public var editableMCPName = ""
    @Published public var editableMCPCommand = ""
    @Published public var editableMCPURL = ""
    @Published public var editableMCPTransport: MCPServerConfig.Transport = .stdio

    private let store: any AppStateStore
    private let processStatus: (Int32) -> Bool
    private let openPath: (String) -> Void
    private let revealPath: (String) -> Void
    private let quitAction: () -> Void
    private let diagnosticsProvider: @Sendable (ServerConfig) async -> RuntimeDiagnostics
    private var diagnosticsTask: Task<Void, Never>?

    public init(
        store: any AppStateStore = FileAppStateStore(),
        processStatus: @escaping (Int32) -> Bool = { ServerProcessState.isProcessRunning($0) },
        openPath: @escaping (String) -> Void,
        revealPath: @escaping (String) -> Void,
        quitAction: @escaping () -> Void,
        diagnosticsProvider: @escaping @Sendable (ServerConfig) async -> RuntimeDiagnostics
    ) {
        self.store = store
        self.processStatus = processStatus
        self.openPath = openPath
        self.revealPath = revealPath
        self.quitAction = quitAction
        self.diagnosticsProvider = diagnosticsProvider

        let initialConfig = (try? store.loadConfig()) ?? ServerConfig()
        let initialLaunchState = (try? store.loadLaunchState()) ?? AppLaunchState()
        self.config = initialConfig
        self.launchState = initialLaunchState
        self.editablePort = String(initialConfig.port)
        self.editableModelsDirectory = ServerConfig.defaultModelsDirectory
        self.editableListenHost = initialConfig.listenHost
        self.editableMCPEnabled = initialConfig.mcpEnabled
        self.serverState = nil
        syncEditableFields()
        refreshStatus()
    }

    public var isRunning: Bool {
        guard let serverState else { return false }
        return processStatus(serverState.pid)
    }

    public var hasUnmanagedRunningServer: Bool {
        endpointReachable && !isRunning
    }

    public var isServerAvailable: Bool {
        isRunning || endpointReachable
    }

    public var serverActionTitle: String {
        if isRunning {
            return "Stop"
        }
        if hasUnmanagedRunningServer {
            return "Running"
        }
        return "Start"
    }

    public var canToggleServer: Bool {
        !hasUnmanagedRunningServer && !isBusy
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
        let host = serverState?.host ?? config.listenHost
        let port = serverState?.port ?? config.port
        return "\(host):\(port)"
    }

    public var serverStatusText: String {
        if isRunning {
            return "Running"
        }
        if hasUnmanagedRunningServer {
            return "Running (detected)"
        }
        return "Stopped"
    }

    public var mcpSummaryText: String {
        guard config.mcpEnabled else { return "Disabled" }
        return "\(config.mcpServers.count) configured"
    }

    public func reload() {
        config = (try? store.loadConfig()) ?? ServerConfig()
        launchState = (try? store.loadLaunchState()) ?? AppLaunchState()
        syncEditableFields()
        refreshStatus()
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    public func refreshStatus() {
        switch ServerProcessState.load() {
        case .success(let state) where processStatus(state.pid):
            serverState = state
        case .success(let state):
            try? ServerProcessState.removeIfOwnedByProcess(state.pid)
            serverState = nil
        case .failure:
            serverState = nil
        }
    }

    public func refreshDiagnostics() async {
        let diagnostics = await diagnosticsProvider(config)
        endpointReachable = diagnostics.endpointReachable
        providerState = diagnostics.providerState
        mcpState = diagnostics.mcpState
    }

    public func setBusy(_ value: Bool) {
        isBusy = value
    }

    public func completeOnboarding(modelsDirectory: String, port: String, expose: Bool) throws {
        editableModelsDirectory = modelsDirectory
        editablePort = port
        editableListenHost = expose ? "0.0.0.0" : "127.0.0.1"
        try saveSettings()
        launchState.hasCompletedOnboarding = true
        try store.saveLaunchState(launchState)
    }

    public func saveSettings() throws {
        guard let port = Int(editablePort), (1...65535).contains(port) else {
            throw MenuBarViewModelError.invalidPort
        }

        let listenHost = editableListenHost.isEmpty ? "127.0.0.1" : editableListenHost
        let updated = config.with(
            port: port,
            modelsDirectory: editableModelsDirectory,
            listenHost: listenHost,
            mcpEnabled: editableMCPEnabled
        )
        try store.saveConfig(updated)
        config = updated
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    public func addProvider() throws {
        guard !editableProviderName.isEmpty, !editableProviderURL.isEmpty else {
            throw MenuBarViewModelError.invalidProvider
        }
        guard !editableProviderKey.isEmpty else {
            throw MenuBarViewModelError.invalidProviderKey
        }

        var providers = config.providers.filter { $0.name != editableProviderName }
        providers.append(.custom(name: editableProviderName, baseURL: editableProviderURL, apiKey: editableProviderKey))
        let updated = config.with(providers: providers)
        try store.saveConfig(updated)
        config = updated
        editableProviderName = ""
        editableProviderURL = ""
        editableProviderKey = ""
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    public func removeProvider(name: String) throws {
        let updated = config.with(providers: config.providers.filter { $0.name != name })
        try store.saveConfig(updated)
        config = updated
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    public func addMCPServer() throws {
        guard !editableMCPName.isEmpty else {
            throw MenuBarViewModelError.invalidMCPServer
        }

        let server: MCPServerConfig
        switch editableMCPTransport {
        case .stdio:
            guard !editableMCPCommand.isEmpty else {
                throw MenuBarViewModelError.invalidMCPServer
            }
            server = MCPServerConfig(name: editableMCPName, transport: .stdio, command: (editableMCPCommand as NSString).expandingTildeInPath)
        case .streamableHTTP:
            guard !editableMCPURL.isEmpty else {
                throw MenuBarViewModelError.invalidMCPServer
            }
            server = MCPServerConfig(name: editableMCPName, transport: .streamableHTTP, url: editableMCPURL)
        }

        var servers = config.mcpServers.filter { $0.name != editableMCPName }
        servers.append(server)
        let updated = config.with(mcpEnabled: true, mcpServers: servers)
        try store.saveConfig(updated)
        config = updated
        editableMCPEnabled = true
        editableMCPName = ""
        editableMCPCommand = ""
        editableMCPURL = ""
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    public func removeMCPServer(name: String) throws {
        let servers = config.mcpServers.filter { $0.name != name }
        let updated = config.with(mcpEnabled: !servers.isEmpty && config.mcpEnabled, mcpServers: servers)
        try store.saveConfig(updated)
        config = updated
        editableMCPEnabled = updated.mcpEnabled
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    public func openModelsDirectory() {
        openPath(config.modelsDirectory)
    }

    public func revealConfig() {
        revealPath(ServerConfig.configPath)
    }

    public func quit() {
        quitAction()
    }

    private func syncEditableFields() {
        editablePort = String(config.port)
        editableModelsDirectory = config.modelsDirectory
        editableListenHost = config.listenHost
        editableMCPEnabled = config.mcpEnabled
    }

    private func scheduleDiagnosticsRefresh() {
        diagnosticsTask?.cancel()
        diagnosticsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshDiagnostics()
        }
    }

    deinit {
        diagnosticsTask?.cancel()
    }

    public static func loadRuntimeDiagnostics(config: ServerConfig) async -> RuntimeDiagnostics {
        let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
        guard let healthURL = URL(string: "http://\(host):\(config.port)/health") else {
            return RuntimeDiagnostics(
                endpointReachable: false,
                providerState: config.providers.isEmpty ? .unavailable : .unknown,
                mcpState: config.mcpServers.isEmpty ? .unavailable : .unknown
            )
        }

        var request = URLRequest(url: healthURL)
        request.timeoutInterval = 1.5
        let endpointReachable: Bool
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            endpointReachable = (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return RuntimeDiagnostics(
                endpointReachable: false,
                providerState: config.providers.isEmpty ? .unavailable : .unhealthy,
                mcpState: config.mcpServers.isEmpty ? .unavailable : .unhealthy
            )
        }

        async let providerState = loadProviderState(config: config, host: host)
        async let mcpState = loadMCPState(config: config, host: host)
        return await RuntimeDiagnostics(
            endpointReachable: endpointReachable,
            providerState: providerState,
            mcpState: mcpState
        )
    }

    private static func loadProviderState(config: ServerConfig, host: String) async -> ServiceIndicatorState {
        guard !config.providers.isEmpty else {
            return .unavailable
        }
        guard let url = URL(string: "http://\(host):\(config.port)/v1/models") else {
            return .unhealthy
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return .unhealthy
            }
            let models = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: data)
            let availableIDs = Set(models.data.map(\.id))
            let configuredNames = config.providers.map(\.name)
            let allPresent = configuredNames.allSatisfy { name in
                availableIDs.contains { $0.hasPrefix(name + "/") }
            }
            return allPresent ? .healthy : .unhealthy
        } catch {
            return .unhealthy
        }
    }

    private static func loadMCPState(config: ServerConfig, host: String) async -> ServiceIndicatorState {
        guard !config.mcpServers.isEmpty else {
            return .unavailable
        }
        guard let url = URL(string: "http://\(host):\(config.port)/mcp/status") else {
            return .unhealthy
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return .unhealthy
            }
            let statusResponse = try JSONCoding.decode(MCPStatusResponse.self, from: data)
            let allConnected = !statusResponse.servers.isEmpty && statusResponse.servers.allSatisfy(\.connected)
            return allConnected ? .healthy : .unhealthy
        } catch {
            return .unhealthy
        }
    }
}

private func defaultRuntimeDiagnosticsProvider(_ config: ServerConfig) async -> RuntimeDiagnostics {
    await MenuBarViewModel.loadRuntimeDiagnostics(config: config)
}

public enum MenuBarViewModelError: LocalizedError {
    case invalidPort
    case invalidProvider
    case invalidProviderKey
    case invalidMCPServer
    case launchTimedOut

    public var errorDescription: String? {
        switch self {
        case .invalidPort:
            return "Enter a valid port between 1 and 65535."
        case .invalidProvider:
            return "Provider name and base URL are required."
        case .invalidProviderKey:
            return "Provider API key is required."
        case .invalidMCPServer:
            return "Complete the MCP server fields before saving."
        case .launchTimedOut:
            return "Server launch timed out before status became available."
        }
    }
}
