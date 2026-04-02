import AppKit
import Combine
import Foundation
import LLMServerModels
import os.log

public enum ServiceIndicatorState: Equatable, Sendable {
    case unknown
    case healthy
    case degraded
    case unhealthy
    case unavailable

    public var label: String {
        switch self {
        case .unknown: return "Checking"
        case .healthy: return "Healthy"
        case .degraded: return "Degraded"
        case .unhealthy: return "Issue"
        case .unavailable: return "Not Configured"
        }
    }
}

public struct ProviderDiagnostic: Equatable, Sendable {
    public let name: String
    public let baseURL: String
    public let state: ServiceIndicatorState

    public init(name: String, baseURL: String, state: ServiceIndicatorState) {
        self.name = name
        self.baseURL = baseURL
        self.state = state
    }
}

public struct MCPServerDiagnostic: Equatable, Sendable {
    public let name: String
    public let connected: Bool
    public let toolCount: Int
    public let lastError: String?
    public let tools: [MCPToolDescriptor]

    public init(name: String, connected: Bool, toolCount: Int, lastError: String?, tools: [MCPToolDescriptor] = []) {
        self.name = name
        self.connected = connected
        self.toolCount = toolCount
        self.lastError = lastError
        self.tools = tools
    }
}

public struct RuntimeDiagnostics: Equatable, Sendable {
    public let endpointReachable: Bool
    public let providerState: ServiceIndicatorState
    public let mcpState: ServiceIndicatorState
    public let providerDetails: [ProviderDiagnostic]
    public let mcpDetails: [MCPServerDiagnostic]

    public init(
        endpointReachable: Bool = false,
        providerState: ServiceIndicatorState = .unavailable,
        mcpState: ServiceIndicatorState = .unavailable,
        providerDetails: [ProviderDiagnostic] = [],
        mcpDetails: [MCPServerDiagnostic] = []
    ) {
        self.endpointReachable = endpointReachable
        self.providerState = providerState
        self.mcpState = mcpState
        self.providerDetails = providerDetails
        self.mcpDetails = mcpDetails
    }
}

public struct LocalModelInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let sizeBytes: Int64
    public let isRemote: Bool

    public init(id: String, name: String, path: String, sizeBytes: Int64, isRemote: Bool = false) {
        self.id = id
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.isRemote = isRemote
    }

    public var formattedSize: String {
        let gb = Double(sizeBytes) / 1_073_741_824
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        let mb = Double(sizeBytes) / 1_048_576
        if mb >= 1 { return String(format: "%.0f MB", mb) }
        if sizeBytes == 0 { return "" }
        return "\(sizeBytes / 1024) KB"
    }

    public var provider: String {
        guard let slash = name.firstIndex(of: "/") else { return "Other" }
        return String(name[..<slash])
    }

    public var shortName: String {
        guard let slash = name.firstIndex(of: "/") else { return name }
        return String(name[name.index(after: slash)...])
    }
}

@MainActor
public final class MenuBarViewModel: ObservableObject {
    @Published public private(set) var config: ServerConfig
    @Published public private(set) var launchState: AppLaunchState
    @Published public private(set) var isBusy = false
    @Published public private(set) var endpointReachable = false
    @Published public private(set) var providerState: ServiceIndicatorState = .unavailable
    @Published public private(set) var mcpState: ServiceIndicatorState = .unavailable
    @Published public private(set) var providerDiagnostics: [ProviderDiagnostic] = []
    @Published public private(set) var mcpDiagnostics: [MCPServerDiagnostic] = []
    @Published public private(set) var discoveredLocalModels: [LocalModelInfo] = []
    @Published public private(set) var discoveredRemoteModels: [LocalModelInfo] = []
    @Published public private(set) var requestLog: [RequestLogEntry] = []
    @Published public private(set) var lastDiagnosticsRefreshDate: Date?
    @Published public var lastError: String?
    @Published public var showingAbout = false
    @Published public var editablePort: String
    @Published public var editableModelsDirectory: String
    @Published public var editableListenHost: String
    @Published public var editableMCPEnabled: Bool
    @Published public var editableAuthToken: String
    @Published public var editableLogLevel: LogLevel
    @Published public var editableMaxConcurrentInferenceSlots: Int
    @Published public var editableMaxInferenceQueueDepth: Int
    private let store: any AppStateStore
    private let quitAction: () -> Void
    public var stopServerAction: (() -> Void)?
    public var quitMenuBarAction: (() -> Void)?
    public var quitAllAction: (() -> Void)?
    private let diagnosticsProvider: @Sendable (ServerConfig) async -> RuntimeDiagnostics
    private let configMutator: (@Sendable (ServerConfig) async throws -> ServerConfig)?
    private var diagnosticsTask: Task<Void, Never>?
    private var pollingTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?

    public var isPolling: Bool { pollingTask != nil }

    public init(
        store: any AppStateStore = FileAppStateStore(),
        quitAction: @escaping () -> Void,
        diagnosticsProvider: @escaping @Sendable (ServerConfig) async -> RuntimeDiagnostics,
        configMutator: (@Sendable (ServerConfig) async throws -> ServerConfig)? = nil
    ) {
        self.store = store
        self.quitAction = quitAction
        self.diagnosticsProvider = diagnosticsProvider
        self.configMutator = configMutator

        let initialConfig = (try? store.loadConfig()) ?? ServerConfig()
        let initialLaunchState = (try? store.loadLaunchState()) ?? AppLaunchState()
        self.config = initialConfig
        self.launchState = initialLaunchState
        self.editablePort = String(initialConfig.port)
        self.editableModelsDirectory = initialConfig.modelsDirectory
        self.editableListenHost = initialConfig.listenHost
        self.editableMCPEnabled = initialConfig.mcpEnabled
        self.editableAuthToken = initialConfig.authToken ?? ""
        self.editableLogLevel = initialConfig.logLevel
        self.editableMaxConcurrentInferenceSlots = initialConfig.maxConcurrentInferenceSlots
        self.editableMaxInferenceQueueDepth = initialConfig.maxInferenceQueueDepth
        syncEditableFields()
    }

    public var isRunning: Bool {
        endpointReachable
    }

    public var isServerAvailable: Bool {
        endpointReachable
    }

    public var serverActionTitle: String {
        endpointReachable ? "Stop" : "Start"
    }

    public var canToggleServer: Bool {
        !isBusy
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
        let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
        return "\(host):\(config.port)"
    }

    public var serverStatusText: String {
        endpointReachable ? "Running" : "Stopped"
    }

    public var configFilePath: String {
        store.configFilePath
    }

    public var discoveredModels: [LocalModelInfo] {
        discoveredLocalModels
    }

    public func refreshDiagnostics() async {
        let diagnostics = await diagnosticsProvider(config)
        endpointReachable = diagnostics.endpointReachable
        providerState = diagnostics.providerState
        mcpState = diagnostics.mcpState
        providerDiagnostics = diagnostics.providerDetails
        mcpDiagnostics = diagnostics.mcpDetails
        lastDiagnosticsRefreshDate = Date()
    }

    public func refreshProviderDiagnostics() async {
        let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
        guard let url = URL(string: "http://\(host):\(config.port)/health") else {
            endpointReachable = false
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.5
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            endpointReachable = (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            endpointReachable = false
        }
        guard endpointReachable else {
            providerState = config.providers.isEmpty ? .unavailable : .unhealthy
            providerDiagnostics = config.providers.map {
                ProviderDiagnostic(name: $0.name, baseURL: $0.baseURL, state: .unhealthy)
            }
            return
        }
        let pd = await Self.loadProviderDiagnostics(config: config, host: host)
        if pd.isEmpty {
            providerState = .unavailable
        } else if pd.allSatisfy({ $0.state == .healthy }) {
            providerState = .healthy
        } else if pd.contains(where: { $0.state == .healthy }) {
            providerState = .degraded
        } else {
            providerState = .unhealthy
        }
        providerDiagnostics = pd
        lastDiagnosticsRefreshDate = Date()
    }

    public func refreshMCPDiagnostics() async {
        let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
        let md = await Self.loadMCPDiagnostics(config: config, host: host)
        if md.isEmpty {
            mcpState = .unavailable
        } else if md.allSatisfy(\.connected) {
            mcpState = .healthy
        } else if md.contains(where: \.connected) {
            mcpState = .degraded
        } else {
            mcpState = .unhealthy
        }
        mcpDiagnostics = md
    }

    public func refreshEndpointReachability() async {
        let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
        guard let url = URL(string: "http://\(host):\(config.port)/health") else {
            endpointReachable = false
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.5
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            endpointReachable = (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            endpointReachable = false
        }
    }

    public func setBusy(_ value: Bool) {
        isBusy = value
    }

    public func scanModels() {
        let directory = config.modelsDirectory
        let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
        let port = config.port
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            guard let self else { return }
            async let localFetch = Self.fetchModelsFromServer(host: host, port: port, path: "/models/local", isRemote: false)
            async let remoteFetch = Self.fetchModelsFromServer(host: host, port: port, path: "/models/remote", isRemote: true)
            let (serverLocal, serverRemote) = await (localFetch, remoteFetch)
            guard !Task.isCancelled else { return }
            if let local = serverLocal, let remote = serverRemote {
                discoveredLocalModels = local
                discoveredRemoteModels = remote
                return
            }
            let local = await Task.detached { Self.discoverModels(in: directory) }.value
            guard !Task.isCancelled else { return }
            discoveredLocalModels = local
        }
    }

    public func fetchLog() async {
        let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
        guard let url = URL(string: "http://\(host):\(config.port)/log") else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let response = try JSONCoding.decode(RequestLogResponse.self, from: data)
            requestLog = response.entries.reversed()
        } catch {
            os_log(.error, "MenuBarViewModel: fetchLog failed: %{public}@", error.localizedDescription)
        }
    }

    public func clearLog() async {
        let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
        guard let url = URL(string: "http://\(host):\(config.port)/log") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 3
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let code = (response as? HTTPURLResponse)?.statusCode,
              (200..<300).contains(code) else { return }
        requestLog = []
    }

    public func resetToDefaults() throws {
        let defaults = ServerConfig(modelsDirectory: config.modelsDirectory)
        try store.saveConfig(defaults)
        config = defaults
        syncEditableFields()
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
        editableModelsDirectory = (modelsDirectory as NSString).expandingTildeInPath
        editablePort = port
        editableListenHost = expose ? "0.0.0.0" : "127.0.0.1"
        try await saveSettings()
        launchState.hasCompletedOnboarding = true
        try store.saveLaunchState(launchState)
    }

    public func saveSettings() async throws {
        guard let port = Int(editablePort), (1...65535).contains(port) else {
            throw MenuBarViewModelError.invalidPort
        }

        let listenHost = editableListenHost.isEmpty ? "127.0.0.1" : editableListenHost
        let expandedModelsDir = (editableModelsDirectory as NSString).expandingTildeInPath
        let authToken: String?? = editableAuthToken.isEmpty ? .some(nil) : .some(editableAuthToken)
        let updated = config.with(
            port: port,
            modelsDirectory: expandedModelsDir,
            authToken: authToken,
            listenHost: listenHost,
            mcpEnabled: editableMCPEnabled,
            logLevel: editableLogLevel,
            maxConcurrentInferenceSlots: editableMaxConcurrentInferenceSlots,
            maxInferenceQueueDepth: editableMaxInferenceQueueDepth
        )
        let result = try await applyMutation(updated)
        config = result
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
        guard !apiKey.isEmpty || !filteredEnv.isEmpty else {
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
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    public func removeProvider(name: String) async throws {
        let updated = config.with(providers: config.providers.filter { $0.name != name })
        let result = try await applyMutation(updated)
        config = result
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    public func upsertMCPServer(
        editingName: String? = nil,
        name: String,
        transport: MCPServerConfig.Transport,
        command: String,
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
        editableMCPEnabled = result.mcpEnabled
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    public func removeMCPServer(name: String) async throws {
        let servers = config.mcpServers.filter { $0.name != name }
        let updated = config.with(mcpEnabled: !servers.isEmpty && config.mcpEnabled, mcpServers: servers)
        let result = try await applyMutation(updated)
        config = result
        editableMCPEnabled = result.mcpEnabled
        lastError = nil
        scheduleDiagnosticsRefresh()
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

    private func syncEditableFields() {
        editablePort = String(config.port)
        editableModelsDirectory = config.modelsDirectory
        editableListenHost = config.listenHost
        editableMCPEnabled = config.mcpEnabled
        editableAuthToken = config.authToken ?? ""
        editableLogLevel = config.logLevel
        editableMaxConcurrentInferenceSlots = config.maxConcurrentInferenceSlots
        editableMaxInferenceQueueDepth = config.maxInferenceQueueDepth
    }

    public func startDiagnosticsPolling(interval: Duration = .seconds(10)) {
        pollingTask?.cancel()
        pollingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.refreshProviderDiagnostics()
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stopDiagnosticsPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    private func scheduleDiagnosticsRefresh() {
        diagnosticsTask?.cancel()
        diagnosticsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshDiagnostics()
        }
    }

    private func applyMutation(_ updated: ServerConfig) async throws -> ServerConfig {
        try store.saveConfig(updated)
        if endpointReachable, let mutator = configMutator {
            let result = try await mutator(updated)
            try? store.saveConfig(result)
            return result
        }
        return updated
    }

    deinit {
        diagnosticsTask?.cancel()
        pollingTask?.cancel()
        scanTask?.cancel()
    }

    private nonisolated static func fetchModelsFromServer(host: String, port: Int, path: String, isRemote: Bool) async -> [LocalModelInfo]? {
        guard let url = URL(string: "http://\(host):\(port)\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            let models = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: data)
            return models.data.map { model in
                LocalModelInfo(id: model.id, name: model.id, path: "", sizeBytes: 0, isRemote: isRemote)
            }
        } catch {
            return nil
        }
    }

    private nonisolated static func discoverModels(in directory: String) -> [LocalModelInfo] {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(atPath: directory) else { return [] }
        var result: [LocalModelInfo] = []
        for name in contents.sorted() {
            let fullPath = (directory as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue else { continue }
            let configPath = (fullPath as NSString).appendingPathComponent("config.json")
            guard fm.fileExists(atPath: configPath) else { continue }
            let size = directorySize(at: fullPath, fm: fm)
            result.append(LocalModelInfo(id: fullPath, name: name, path: fullPath, sizeBytes: size, isRemote: false))
        }
        return result
    }

    private nonisolated static func directorySize(at path: String, fm: FileManager) -> Int64 {
        guard let enumerator = fm.enumerator(atPath: path) else { return 0 }
        var total: Int64 = 0
        for case let file as String in enumerator {
            let filePath = (path as NSString).appendingPathComponent(file)
            let attrs = try? fm.attributesOfItem(atPath: filePath)
            total += (attrs?[.size] as? Int64) ?? 0
        }
        return total
    }

    public nonisolated static func loadRuntimeDiagnostics(config: ServerConfig) async -> RuntimeDiagnostics {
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

        async let providerResult = loadProviderDiagnostics(config: config, host: host)
        async let mcpResult = loadMCPDiagnostics(config: config, host: host)
        let (pd, md) = await (providerResult, mcpResult)

        let providerState: ServiceIndicatorState
        if pd.isEmpty {
            providerState = .unavailable
        } else if pd.allSatisfy({ $0.state == .healthy }) {
            providerState = .healthy
        } else if pd.contains(where: { $0.state == .healthy }) {
            providerState = .degraded
        } else {
            providerState = .unhealthy
        }

        let mcpState: ServiceIndicatorState
        if md.isEmpty {
            mcpState = .unavailable
        } else if md.allSatisfy(\.connected) {
            mcpState = .healthy
        } else if md.contains(where: \.connected) {
            mcpState = .degraded
        } else {
            mcpState = .unhealthy
        }

        return RuntimeDiagnostics(
            endpointReachable: endpointReachable,
            providerState: providerState,
            mcpState: mcpState,
            providerDetails: pd,
            mcpDetails: md
        )
    }

    nonisolated static func loadProviderDiagnostics(config: ServerConfig, host: String) async -> [ProviderDiagnostic] {
        guard !config.providers.isEmpty else { return [] }
        guard let url = URL(string: "http://\(host):\(config.port)/v1/models") else {
            return config.providers.map { ProviderDiagnostic(name: $0.name, baseURL: $0.baseURL, state: .unhealthy) }
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return config.providers.map { ProviderDiagnostic(name: $0.name, baseURL: $0.baseURL, state: .unhealthy) }
            }
            let models = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: data)
            let availableIDs = Set(models.data.map(\.id))
            return config.providers.map { provider in
                let present = availableIDs.contains { $0.hasPrefix(provider.name + "/") }
                return ProviderDiagnostic(name: provider.name, baseURL: provider.baseURL, state: present ? .healthy : .unhealthy)
            }
        } catch {
            return config.providers.map { ProviderDiagnostic(name: $0.name, baseURL: $0.baseURL, state: .unhealthy) }
        }
    }

    nonisolated static func loadMCPDiagnostics(config: ServerConfig, host: String) async -> [MCPServerDiagnostic] {
        guard !config.mcpServers.isEmpty else { return [] }

        return await withTaskGroup(of: MCPServerDiagnostic.self) { group in
            for server in config.mcpServers {
                group.addTask {
                    guard let url = URL(string: "http://\(host):\(config.port)/mcp/servers/\(server.name)/health") else {
                        return MCPServerDiagnostic(name: server.name, connected: false, toolCount: 0, lastError: "Endpoint unreachable")
                    }
                    var request = URLRequest(url: url)
                    request.timeoutInterval = 4
                    do {
                        let (data, response) = try await URLSession.shared.data(for: request)
                        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                            return MCPServerDiagnostic(name: server.name, connected: false, toolCount: 0, lastError: nil)
                        }
                        let summary = try JSONCoding.decode(MCPServerSummary.self, from: data)
                        return MCPServerDiagnostic(
                            name: summary.name,
                            connected: summary.connected,
                            toolCount: summary.toolCount,
                            lastError: summary.lastError,
                            tools: summary.tools ?? []
                        )
                    } catch {
                        return MCPServerDiagnostic(name: server.name, connected: false, toolCount: 0, lastError: nil)
                    }
                }
            }
            var results: [MCPServerDiagnostic] = []
            for await result in group {
                results.append(result)
            }
            let order = Dictionary(uniqueKeysWithValues: config.mcpServers.enumerated().map { ($0.element.name, $0.offset) })
            return results.sorted { (order[$0.name] ?? 0) < (order[$1.name] ?? 0) }
        }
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
