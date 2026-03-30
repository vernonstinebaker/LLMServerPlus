import Foundation
import Testing
import LLMServerCLI
import LLMServerModels
import LLMServerUI
import Providers

@Suite("Menu Bar UI Tests")
@MainActor
struct MenuBarViewModelTests {
    @Test("onboarding persists config and launch state")
    func onboardingPersistsState() async throws {
        let store = InMemoryAppStateStore()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        #expect(viewModel.needsOnboarding)
        try await viewModel.completeOnboarding(modelsDirectory: "/tmp/models", port: "18080", expose: true)

        #expect(!viewModel.needsOnboarding)
        let config = try store.loadConfig()
        #expect(config.modelsDirectory == "/tmp/models")
        #expect(config.port == 18080)
        #expect(config.listenHost == "0.0.0.0")
    }

    @Test("settings save updates persisted config")
    func settingsSave() async throws {
        let store = InMemoryAppStateStore(config: ServerConfig(port: ServerConfig.defaultPort, modelsDirectory: "/a"), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        viewModel.editablePort = "18090"
        viewModel.editableModelsDirectory = "/b"
        viewModel.editableListenHost = "0.0.0.0"
        viewModel.editableMCPEnabled = true
        try await viewModel.saveSettings()

        let config = try store.loadConfig()
        #expect(config.port == 18090)
        #expect(config.modelsDirectory == "/b")
        #expect(config.listenHost == "0.0.0.0")
        #expect(config.mcpEnabled)
    }

    @Test("successful settings actions clear stale errors")
    func successfulActionsClearErrors() async throws {
        let providerName = "proxy-\(UUID().uuidString)"

        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true, providerState: .healthy, mcpState: .healthy) }
        )

        viewModel.lastError = "stale"
        viewModel.editablePort = "18090"
        try await viewModel.saveSettings()
        await Task.yield()
        #expect(viewModel.lastError == nil)

        viewModel.lastError = "stale"
        viewModel.editableProviderName = providerName
        viewModel.editableProviderURL = "http://localhost:8080/v1"
        viewModel.editableProviderKey = "secret"
        try await viewModel.addProvider()
        await Task.yield()
        #expect(viewModel.lastError == nil)

        viewModel.lastError = "stale"
        viewModel.editableMCPTransport = MCPServerConfig.Transport.stdio
        viewModel.editableMCPName = "webdav"
        viewModel.editableMCPCommand = "~/bin/webdav-mcp"
        try await viewModel.addMCPServer()
        await Task.yield()
        #expect(viewModel.lastError == nil)
    }

    @Test("latest explicit diagnostics refresh result wins")
    func latestExplicitDiagnosticsRefreshResultWins() async throws {
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let callCount = LockedCounter()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in
                let index = await callCount.increment()
                if index == 1 {
                    try? await Task.sleep(for: .milliseconds(80))
                    return RuntimeDiagnostics(endpointReachable: false, providerState: .unhealthy, mcpState: .unhealthy)
                }
                return RuntimeDiagnostics(endpointReachable: true, providerState: .healthy, mcpState: .healthy)
            }
        )

        await viewModel.refreshDiagnostics()
        await viewModel.refreshDiagnostics()

        #expect(viewModel.endpointReachable)
        #expect(viewModel.providerState == .healthy)
        #expect(viewModel.mcpState == .healthy)
    }

    @Test("provider management updates config")
    func providerManagement() async throws {
        let providerName = "proxy-\(UUID().uuidString)"

        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        viewModel.editableProviderName = providerName
        viewModel.editableProviderURL = "http://localhost:8080/v1"
        viewModel.editableProviderKey = "secret"
        try await viewModel.addProvider()
        #expect(try store.loadConfig().providers.contains { $0.name == providerName })
        #expect(try store.loadConfig().providers.first(where: { $0.name == providerName })?.apiKey == "secret")

        try await viewModel.removeProvider(name: providerName)
        #expect(!(try store.loadConfig().providers.contains { $0.name == providerName }))
    }

    @Test("mcp management updates config")
    func mcpManagement() async throws {
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        viewModel.editableMCPTransport = MCPServerConfig.Transport.stdio
        viewModel.editableMCPName = "webdav"
        viewModel.editableMCPCommand = "~/bin/webdav-mcp"
        try await viewModel.addMCPServer()
        let config = try store.loadConfig()
        #expect(config.mcpEnabled)
        #expect(config.mcpServers.contains { $0.name == "webdav" && $0.command?.hasSuffix("/bin/webdav-mcp") == true })

        try await viewModel.removeMCPServer(name: "webdav")
        #expect((try store.loadConfig().mcpServers).isEmpty)
    }

    @Test("diagnostics can mark server reachable without process state")
    func diagnosticsExposeReachability() async {
        let store = InMemoryAppStateStore(config: ServerConfig(port: ServerConfig.defaultPort, modelsDirectory: "/models"), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            processStatus: { _ in false },
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true, providerState: .healthy, mcpState: .unhealthy) }
        )

        await viewModel.refreshDiagnostics()

        #expect(viewModel.isServerAvailable)
        #expect(viewModel.hasUnmanagedRunningServer)
        #expect(viewModel.serverStatusText == "Running (detected)")
        #expect(viewModel.serverActionTitle == "Running")
        #expect(viewModel.canToggleServer)
        #expect(viewModel.providerState == ServiceIndicatorState.healthy)
        #expect(viewModel.mcpState == ServiceIndicatorState.unhealthy)
    }

    @Test("saved config is loaded into editable directory field")
    func savedModelsDirectoryLoadsIntoEditableField() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: ServerConfig.defaultPort, modelsDirectory: "/Users/user/MLXModels"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        #expect(viewModel.editableModelsDirectory == "/Users/user/MLXModels")
    }

    @Test("configured MCP servers report as unknown until diagnostics run")
    func configuredMCPServersDefaultToUnknownState() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(
                port: ServerConfig.defaultPort,
                modelsDirectory: "/models",
                mcpEnabled: true,
                mcpServers: [MCPServerConfig(name: "playwright", transport: .streamableHTTP, url: "http://example.com/mcp")]
            ),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        #expect(viewModel.effectiveMCPState == .unknown)
    }

    @Test("configured providers report as unknown until diagnostics run")
    func configuredProvidersDefaultToUnknownState() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(
                port: ServerConfig.defaultPort,
                modelsDirectory: "/models",
                providers: [.custom(name: "openrouter", baseURL: "https://openrouter.ai/api/v1")]
            ),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        #expect(viewModel.effectiveProviderState == .unknown)
    }
    @Test("auth token saved when non-empty")
    func authTokenSaved() async throws {
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(store: store, quitAction: {}, diagnosticsProvider: { _ in RuntimeDiagnostics() })
        viewModel.editableAuthToken = "my-secret"
        try await viewModel.saveSettings()
        #expect(try store.loadConfig().authToken == "my-secret")
    }

    @Test("auth token cleared when empty")
    func authTokenClearedWhenEmpty() async throws {
        let store = InMemoryAppStateStore(config: ServerConfig(authToken: "existing"), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(store: store, quitAction: {}, diagnosticsProvider: { _ in RuntimeDiagnostics() })
        viewModel.editableAuthToken = ""
        try await viewModel.saveSettings()
        #expect(try store.loadConfig().authToken == nil)
    }

    @Test("log level persisted via saveSettings")
    func logLevelPersisted() async throws {
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(store: store, quitAction: {}, diagnosticsProvider: { _ in RuntimeDiagnostics() })
        viewModel.editableLogLevel = .debug
        try await viewModel.saveSettings()
        #expect(try store.loadConfig().logLevel == .debug)
    }

    @Test("resetToDefaults restores port and log level")
    func resetToDefaults() throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 9999, logLevel: .error),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(store: store, quitAction: {}, diagnosticsProvider: { _ in RuntimeDiagnostics() })
        try viewModel.resetToDefaults()
        let config = try store.loadConfig()
        #expect(config.port == ServerConfig.defaultPort)
        #expect(config.logLevel == .info)
    }

    @Test("configFilePath is exposed from store")
    func configFilePathExposed() {
        let store = InMemoryAppStateStore(configFilePath: "/tmp/test-cfg.json")
        let viewModel = MenuBarViewModel(store: store, quitAction: {}, diagnosticsProvider: { _ in RuntimeDiagnostics() })
        #expect(viewModel.configFilePath == "/tmp/test-cfg.json")
    }
}

private actor LockedCounter {
    private var value = 0

    func increment() -> Int {
        value += 1
        return value
    }
}
