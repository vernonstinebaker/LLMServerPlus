import Foundation
import LLMServerCLI
import LLMServerModels
import LLMServerUI
import Providers
import Testing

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
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: ServerConfig.defaultPort, modelsDirectory: "/a"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        viewModel.editableConfig.port = 18090
        viewModel.editableConfig.modelsDirectory = "/b"
        viewModel.editableConfig.listenHost = "0.0.0.0"
        viewModel.editableConfig.mcpEnabled = true
        viewModel.editableConfig.localTopP = 0.88
        viewModel.editableConfig.localKVBits = 8
        try await viewModel.saveSettings()

        let config = try store.loadConfig()
        #expect(config.port == 18090)
        #expect(config.modelsDirectory == "/b")
        #expect(config.listenHost == "0.0.0.0")
        #expect(config.mcpEnabled)
        #expect(config.localTopP == 0.88)
        #expect(config.localKVBits == 8)
    }

    @Test("successful settings actions clear stale errors")
    func successfulActionsClearErrors() async throws {
        let providerName = "proxy-\(UUID().uuidString)"

        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in
                RuntimeDiagnostics(endpointReachable: true, providerState: .healthy, mcpState: .healthy)
            }
        )

        viewModel.lastError = "stale"
        viewModel.editableConfig.port = 18090
        try await viewModel.saveSettings()
        await Task.yield()
        #expect(viewModel.lastError == nil)

        viewModel.lastError = "stale"
        try await viewModel.upsertProvider(
            name: providerName,
            baseURL: "http://localhost:8080/v1",
            apiKey: "secret",
            env: [:],
            enabled: true
        )
        await Task.yield()
        #expect(viewModel.lastError == nil)

        viewModel.lastError = "stale"
        try await viewModel.upsertMCPServer(
            name: "webdav",
            transport: .stdio,
            command: "~/bin/webdav-mcp",
            arguments: [],
            url: "",
            toolPrefix: "",
            environment: [:],
            enabled: true
        )
        await Task.yield()
        #expect(viewModel.lastError == nil)
    }

    @Test("latest explicit diagnostics refresh result wins")
    func latestExplicitDiagnosticsRefreshResultWins() async {
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let callCount = LockedCounter()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in
                let index = await callCount.increment()
                if index == 1 {
                    try? await Task.sleep(for: .milliseconds(20))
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

    @Test("diagnostics refresh stores typed server diagnostics")
    func diagnosticsRefreshStoresTypedServerDiagnostics() async {
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let runtime = LocalRuntimeDiagnostics(
            backendIdentifier: "mlx",
            streamMode: .scopedNewStream,
            appliedWiredLimitMB: 100,
            activeModelID: "org/model"
        )
        let memory = MemoryDiagnostics(
            physicalMemoryBytes: 1000,
            mlxMemoryCacheLimitBytes: 500,
            appliedWiredLimitMB: 100
        )
        let models = ModelsDiagnostics(
            models: [ModelInfo(id: "org/model", name: "model", path: "/models/model", sizeBytes: 1)],
            activeModelID: "org/model"
        )
        let benchmarks = BenchmarkDiagnostics(status: .noResult, message: "No result")
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in
                RuntimeDiagnostics(
                    endpointReachable: true,
                    localRuntime: runtime,
                    memory: memory,
                    models: models,
                    benchmarks: benchmarks
                )
            }
        )

        await viewModel.refreshDiagnostics()

        #expect(viewModel.localRuntimeDiagnostics == runtime)
        #expect(viewModel.memoryDiagnostics == memory)
        #expect(viewModel.modelDiagnostics == models)
        #expect(viewModel.benchmarkDiagnostics == benchmarks)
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

        try await viewModel.upsertProvider(
            name: providerName,
            baseURL: "http://localhost:8080/v1",
            apiKey: "secret",
            env: [:],
            enabled: true
        )
        #expect(try store.loadConfig().providers.contains { $0.name == providerName })
        #expect(try store.loadConfig().providers.first(where: { $0.name == providerName })?.apiKey == "secret")

        try await viewModel.removeProvider(name: providerName)
        #expect(try !(store.loadConfig().providers.contains { $0.name == providerName }))
    }

    @Test("mcp management updates config")
    func mcpManagement() async throws {
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        try await viewModel.upsertMCPServer(
            name: "webdav",
            transport: .stdio,
            command: "~/bin/webdav-mcp",
            arguments: [],
            url: "",
            toolPrefix: "",
            environment: [:],
            enabled: true
        )
        let config = try store.loadConfig()
        #expect(config.mcpEnabled)
        #expect(config.mcpServers.contains { $0.name == "webdav" && $0.command?.hasSuffix("/bin/webdav-mcp") == true })

        try await viewModel.removeMCPServer(name: "webdav")
        #expect(try (store.loadConfig().mcpServers).isEmpty)
    }

    @Test("upsertMCPServer persists explicit stdio arguments")
    func mcpSTDIOArgumentsPersist() async throws {
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        try await viewModel.upsertMCPServer(
            name: "lightpanda-mcp",
            transport: .stdio,
            command: "~/bin/lightpanda-mcp",
            arguments: ["mcp", "--log-level", "debug"],
            url: "",
            toolPrefix: "",
            environment: [:],
            enabled: true
        )

        let saved = try #require(store.loadConfig().mcpServers.first { $0.name == "lightpanda-mcp" })
        #expect(saved.command?.hasSuffix("/bin/lightpanda-mcp") == true)
        #expect(saved.arguments == ["mcp", "--log-level", "debug"])
    }

    @Test("upsertMCPServer persists headers for HTTP transport")
    func mcpHTTPHeadersPersisted() async throws {
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        try await viewModel.upsertMCPServer(
            name: "remote",
            transport: .streamableHTTP,
            command: "",
            arguments: [],
            url: "http://host:9000/mcp",
            toolPrefix: "",
            environment: [:],
            headers: ["Authorization": "Bearer tok", "X-Custom": "val"],
            enabled: true
        )
        let saved = try store.loadConfig().mcpServers.first { $0.name == "remote" }
        #expect(saved?.headers["Authorization"] == "Bearer tok")
        #expect(saved?.headers["X-Custom"] == "val")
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

        #expect(viewModel.editableConfig.modelsDirectory == "/Users/user/MLXModels")
    }

    @Test("configured MCP servers report as unknown until diagnostics run")
    func configuredMCPServersDefaultToUnknownState() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(
                port: ServerConfig.defaultPort,
                modelsDirectory: "/models",
                mcpEnabled: true,
                mcpServers: [MCPServerConfig(
                    name: "playwright",
                    transport: .streamableHTTP,
                    url: "http://example.com/mcp"
                )]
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

    @Test("refreshMCPDiagnostics reloads externally updated config")
    func refreshMCPDiagnosticsReloadsExternalConfig() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: ServerConfig.defaultPort, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        try store.saveConfig(ServerConfig(
            port: ServerConfig.defaultPort,
            modelsDirectory: "/models",
            mcpEnabled: true,
            mcpServers: [
                MCPServerConfig(
                    name: "lightpanda-mcp",
                    transport: .stdio,
                    command: "/Users/user/bin/lightpanda-mcp",
                    arguments: ["mcp"]
                )
            ]
        ))

        await viewModel.refreshMCPDiagnostics()

        #expect(viewModel.config.mcpServers.map(\.name) == ["lightpanda-mcp"])
    }

    @Test("refreshMCPDiagnostics uses injected MCP details when available")
    func refreshMCPDiagnosticsUsesInjectedMCPDetails() async {
        let config = ServerConfig(
            port: ServerConfig.defaultPort,
            modelsDirectory: "/models",
            mcpEnabled: true,
            mcpServers: [
                MCPServerConfig(
                    name: "lightpanda-mcp",
                    transport: .stdio,
                    command: "/Users/user/bin/lightpanda-mcp"
                )
            ]
        )
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in
                RuntimeDiagnostics(
                    endpointReachable: false,
                    mcpState: .healthy,
                    mcpDetails: [MCPServerDiagnostic(
                        name: "lightpanda-mcp",
                        connected: true,
                        toolCount: 2,
                        tools: [
                            MCPToolDescriptor(
                                name: "lightpanda_mcp_navigate",
                                title: "Navigate",
                                description: "Navigate to a page",
                                inputSchema: .object([:]),
                                annotations: .init(readOnlyHint: true)
                            )
                        ]
                    )]
                )
            }
        )

        await viewModel.refreshMCPDiagnostics()

        #expect(viewModel.mcpState == .healthy)
        #expect(viewModel.mcpDiagnostics.first?.name == "lightpanda-mcp")
        #expect(viewModel.mcpDiagnostics.first?.tools.first?.name == "lightpanda_mcp_navigate")
    }

    @Test("refreshDiagnostics preserves unsaved edits while reloading external config")
    func refreshDiagnosticsPreservesUnsavedEdits() async throws {
        let initialConfig = ServerConfig(port: 5801, modelsDirectory: "/models")
        let store = InMemoryAppStateStore(
            config: initialConfig,
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { config in
                RuntimeDiagnostics(
                    endpointReachable: true,
                    mcpState: config.mcpServers.isEmpty ? .unavailable : .healthy
                )
            }
        )

        viewModel.editableConfig.modelsDirectory = "/unsaved-local-edit"
        try store.saveConfig(initialConfig.with(
            mcpEnabled: true,
            mcpServers: [
                MCPServerConfig(
                    name: "lightpanda-mcp",
                    transport: .stdio,
                    command: "/Users/user/bin/lightpanda-mcp",
                    arguments: ["mcp"]
                )
            ]
        ))

        await viewModel.refreshDiagnostics()

        #expect(viewModel.config.mcpServers.map(\.name) == ["lightpanda-mcp"])
        #expect(viewModel.editableConfig.modelsDirectory == "/unsaved-local-edit")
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
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        viewModel.editableConfig.authToken = "my-secret"
        try await viewModel.saveSettings()
        #expect(try store.loadConfig().authToken == "my-secret")
    }

    @Test("auth token cleared when empty")
    func authTokenClearedWhenEmpty() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(authToken: "existing"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        viewModel.editableConfig.authToken = nil
        try await viewModel.saveSettings()
        #expect(try store.loadConfig().authToken == nil)
    }

    @Test("log level persisted via saveSettings")
    func logLevelPersisted() async throws {
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        viewModel.editableConfig.logLevel = .debug
        try await viewModel.saveSettings()
        #expect(try store.loadConfig().logLevel == .debug)
    }

    @Test("resetToDefaults restores port and log level")
    func resetToDefaults() throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 9999, logLevel: .error),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        try viewModel.resetToDefaults()
        let config = try store.loadConfig()
        #expect(config.port == ServerConfig.defaultPort)
        #expect(config.logLevel == .info)
    }

    @Test("actions passed at init are invoked correctly")
    func actionsPassedAtInit() {
        var stopCalled = false
        var quitMenuBarCalled = false
        var quitAllCalled = false
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            stopServerAction: { stopCalled = true },
            quitMenuBarAction: { quitMenuBarCalled = true },
            quitAllAction: { quitAllCalled = true },
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        viewModel.stopServer()
        viewModel.quitMenuBar()
        viewModel.quitAll()

        #expect(stopCalled)
        #expect(quitMenuBarCalled)
        #expect(quitAllCalled)
    }

    @Test("fetchLog preserves empty requestLog when server is offline")
    func fetchLogPreservesStateOnFailure() async {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 59995, modelsDirectory: "/tmp"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        await viewModel.fetchLog()

        #expect(viewModel.requestLog.isEmpty)
    }

    @Test("latest explicit diagnostics refresh result wins")
    func diagnosticsRefreshUpdatesCacheStats() async {
        let expectedStats = PrefixCacheStats(hits: 7, misses: 2, warmups: 1, invalidations: 0)
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in
                RuntimeDiagnostics(endpointReachable: true, cacheStats: expectedStats)
            }
        )

        await viewModel.refreshDiagnostics()

        #expect(viewModel.cacheStats == expectedStats)
    }

    @Test("launchAtLogin reflects stored launch state on init")
    func launchAtLoginReadsStoredState() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(),
            launchState: .init(hasCompletedOnboarding: true, launchAtLogin: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        #expect(viewModel.launchAtLoginEnabled)
    }

    @Test("setLaunchAtLogin(true) persists and calls toggle closure")
    func setLaunchAtLoginTrue() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(),
            launchState: .init(hasCompletedOnboarding: true, launchAtLogin: false)
        )
        let recorder = ToggleCallRecorder()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() },
            launchAtLoginToggle: { enabled in
                await recorder.record(enabled)
            }
        )

        await viewModel.setLaunchAtLogin(true)

        #expect(viewModel.launchAtLoginEnabled)
        #expect(await recorder.calls == [true])
        #expect(try store.loadLaunchState().launchAtLogin)
    }

    @Test("setLaunchAtLogin(false) persists and calls toggle closure")
    func setLaunchAtLoginFalse() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(),
            launchState: .init(hasCompletedOnboarding: true, launchAtLogin: true)
        )
        let recorder = ToggleCallRecorder()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() },
            launchAtLoginToggle: { enabled in
                await recorder.record(enabled)
            }
        )

        await viewModel.setLaunchAtLogin(false)

        #expect(!viewModel.launchAtLoginEnabled)
        #expect(await recorder.calls == [false])
        #expect(try !store.loadLaunchState().launchAtLogin)
    }

    @Test("setLaunchAtLogin sets error and does not persist when toggle throws")
    func setLaunchAtLoginErrorOnThrow() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(),
            launchState: .init(hasCompletedOnboarding: true, launchAtLogin: false)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() },
            launchAtLoginToggle: { _ in
                throw URLError(.cannotConnectToHost)
            }
        )

        await viewModel.setLaunchAtLogin(true)

        #expect(!viewModel.launchAtLoginEnabled)
        #expect(viewModel.lastError != nil)
        #expect(try !store.loadLaunchState().launchAtLogin)
    }
}

private actor LockedCounter {
    private var _value = 0

    func increment() -> Int {
        _value += 1
        return _value
    }

    var count: Int {
        _value
    }

    @Test("AppLaunchState decodes missing launchAtLogin as false (backward compat)")
    func launchStateBackwardCompat() throws {
        let json = Data(#"{"hasCompletedOnboarding":true}"#.utf8)
        let state = try JSONCoding.decode(AppLaunchState.self, from: json)
        #expect(state.hasCompletedOnboarding)
        #expect(!state.launchAtLogin)
    }

    @Test("AppLaunchState decodes missing hasCompletedOnboarding as false (backward compat)")
    func launchStateMissingOnboarding() throws {
        let json = Data(#"{"launchAtLogin":true}"#.utf8)
        let state = try JSONCoding.decode(AppLaunchState.self, from: json)
        #expect(!state.hasCompletedOnboarding)
        #expect(state.launchAtLogin)
    }

    @Test("AppLaunchState decodes empty JSON object as all false")
    func launchStateEmptyObject() throws {
        let json = Data("{}".utf8)
        let state = try JSONCoding.decode(AppLaunchState.self, from: json)
        #expect(!state.hasCompletedOnboarding)
        #expect(!state.launchAtLogin)
    }

    @Test("AppLaunchState round-trips through encode/decode")
    func launchStateRoundTrip() throws {
        let original = AppLaunchState(hasCompletedOnboarding: true, launchAtLogin: true)
        let data = try JSONCoding.encode(original)
        let decoded = try JSONCoding.decode(AppLaunchState.self, from: data)
        #expect(decoded == original)
    }
}

private actor ToggleCallRecorder {
    private var _calls: [Bool] = []

    func record(_ enabled: Bool) {
        _calls.append(enabled)
    }

    var calls: [Bool] {
        _calls
    }
}
