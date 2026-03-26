import Combine
import Foundation
import LLMServerCLI
import LLMServerModels
import Providers

@MainActor
public final class MenuBarViewModel: ObservableObject {
    @Published public private(set) var config: ServerConfig
    @Published public private(set) var launchState: AppLaunchState
    @Published public private(set) var serverState: ServerProcessState?
    @Published public private(set) var isBusy = false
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
    private let launchServer: (ServerConfig) throws -> Void
    private let stopServerAction: () -> Void
    private let openPath: (String) -> Void
    private let revealPath: (String) -> Void
    private let quitAction: () -> Void

    public init(
        store: any AppStateStore = FileAppStateStore(),
        processStatus: @escaping (Int32) -> Bool = { ServerProcessState.isProcessRunning($0) },
        launchServer: @escaping (ServerConfig) throws -> Void,
        stopServerAction: @escaping () -> Void,
        openPath: @escaping (String) -> Void,
        revealPath: @escaping (String) -> Void,
        quitAction: @escaping () -> Void
    ) {
        self.store = store
        self.processStatus = processStatus
        self.launchServer = launchServer
        self.stopServerAction = stopServerAction
        self.openPath = openPath
        self.revealPath = revealPath
        self.quitAction = quitAction

        let initialConfig = (try? store.loadConfig()) ?? ServerConfig()
        let initialLaunchState = (try? store.loadLaunchState()) ?? AppLaunchState()
        self.config = initialConfig
        self.launchState = initialLaunchState
        self.editablePort = String(initialConfig.port)
        self.editableModelsDirectory = initialConfig.modelsDirectory
        self.editableListenHost = initialConfig.listenHost
        self.editableMCPEnabled = initialConfig.mcpEnabled
        self.serverState = nil
        refreshStatus()
    }

    public var isRunning: Bool {
        guard let serverState else { return false }
        return processStatus(serverState.pid)
    }

    public var needsOnboarding: Bool {
        !launchState.hasCompletedOnboarding
    }

    public var endpointText: String {
        let host = serverState?.host ?? config.listenHost
        let port = serverState?.port ?? config.port
        return "\(host):\(port)"
    }

    public var serverStatusText: String {
        isRunning ? "Running" : "Stopped"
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
    }

    public func refreshStatus() {
        switch ServerProcessState.load() {
        case .success(let state) where processStatus(state.pid):
            serverState = state
        case .success:
            try? ServerProcessState.remove()
            serverState = nil
        case .failure:
            serverState = nil
        }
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
    }

    public func addProvider() throws {
        guard !editableProviderName.isEmpty, !editableProviderURL.isEmpty else {
            throw MenuBarViewModelError.invalidProvider
        }
        guard !editableProviderKey.isEmpty else {
            throw MenuBarViewModelError.invalidProviderKey
        }

        try ProviderKeychain.store(editableProviderKey, for: editableProviderName)
        var providers = config.providers.filter { $0.name != editableProviderName }
        providers.append(.custom(name: editableProviderName, baseURL: editableProviderURL))
        let updated = config.with(providers: providers)
        try store.saveConfig(updated)
        config = updated
        editableProviderName = ""
        editableProviderURL = ""
        editableProviderKey = ""
    }

    public func removeProvider(name: String) throws {
        let updated = config.with(providers: config.providers.filter { $0.name != name })
        try store.saveConfig(updated)
        try? ProviderKeychain.delete(for: name)
        config = updated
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
    }

    public func removeMCPServer(name: String) throws {
        let servers = config.mcpServers.filter { $0.name != name }
        let updated = config.with(mcpEnabled: !servers.isEmpty && config.mcpEnabled, mcpServers: servers)
        try store.saveConfig(updated)
        config = updated
        editableMCPEnabled = updated.mcpEnabled
    }

    public func toggleServer() async {
        if isRunning {
            await stopServer()
        } else {
            await startServer()
        }
    }

    public func startServer() async {
        guard !isRunning else {
            refreshStatus()
            return
        }
        isBusy = true
        defer { isBusy = false }

        do {
            try saveSettings()
            try launchServer(config)
            try await waitForServerStart()
            refreshStatus()
        } catch {
            lastError = error.localizedDescription
            refreshStatus()
        }
    }

    public func stopServer() async {
        isBusy = true
        defer { isBusy = false }

        stopServerAction()
        for _ in 0..<20 {
            refreshStatus()
            if !isRunning {
                lastError = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        refreshStatus()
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

    private func waitForServerStart() async throws {
        for _ in 0..<40 {
            refreshStatus()
            if isRunning {
                return
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw MenuBarViewModelError.launchTimedOut
    }

    private func syncEditableFields() {
        editablePort = String(config.port)
        editableModelsDirectory = config.modelsDirectory
        editableListenHost = config.listenHost
        editableMCPEnabled = config.mcpEnabled
    }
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
