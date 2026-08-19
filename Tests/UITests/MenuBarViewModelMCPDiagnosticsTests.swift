import LLMServerModels
import LLMServerUI
import Testing

@MainActor
struct MenuBarViewModelMCPDiagnosticsTests {
    @Test("refreshMCPDiagnostics ignores stale runtime diagnostics provider")
    func refreshMCPDiagnosticsIgnoresRuntimeDiagnosticsProvider() async {
        let config = ServerConfig(
            port: ServerConfig.defaultPort,
            modelsDirectory: "/models",
            mcpEnabled: true,
            mcpServers: [
                MCPServerConfig(
                    name: "cached-down",
                    transport: .stdio,
                    command: "/bin/true"
                )
            ]
        )
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { config in
                await MenuBarViewModel.loadRuntimeDiagnostics(config: config, includeModels: false)
            },
            mcpDiagnosticsFetcher: { _, connect in
                #expect(connect)
                return [MCPServerDiagnostic(name: "cached-down", connected: true, toolCount: 3)]
            }
        )

        await viewModel.refreshMCPDiagnostics()

        #expect(viewModel.mcpState == .healthy)
        #expect(viewModel.mcpDiagnostics == [MCPServerDiagnostic(name: "cached-down", connected: true, toolCount: 3)])
    }

    @Test("refreshDiagnostics does not clobber connected MCP diagnostics")
    func refreshDiagnosticsPreservesConnectedMCPDiagnostics() async {
        let config = ServerConfig(
            port: ServerConfig.defaultPort,
            modelsDirectory: "/models",
            mcpEnabled: true,
            mcpServers: [
                MCPServerConfig(
                    name: "cached-down",
                    transport: .stdio,
                    command: "/bin/true"
                )
            ]
        )
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() },
            mcpDiagnosticsFetcher: { _, connect in
                if connect {
                    return [MCPServerDiagnostic(name: "cached-down", connected: true, toolCount: 3)]
                }
                return [MCPServerDiagnostic(name: "cached-down", connected: false, toolCount: 0)]
            }
        )

        await viewModel.refreshMCPDiagnostics()
        #expect(viewModel.mcpState == .healthy)

        await viewModel.refreshDiagnostics(includeModels: false)

        #expect(viewModel.mcpState == .healthy)
        #expect(viewModel.mcpDiagnostics.first?.connected == true)
        #expect(viewModel.mcpDiagnostics.first?.toolCount == 3)
    }

    @Test("startDiagnosticsPolling refreshes MCP diagnostics immediately")
    func startDiagnosticsPollingRefreshesMCPImmediately() async {
        let config = ServerConfig(
            port: ServerConfig.defaultPort,
            modelsDirectory: "/models",
            mcpEnabled: true,
            mcpServers: [
                MCPServerConfig(
                    name: "poll-now",
                    transport: .stdio,
                    command: "/bin/true"
                )
            ]
        )
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let refreshed = LockedFlag()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() },
            mcpDiagnosticsFetcher: { _, connect in
                #expect(connect)
                await refreshed.set()
                return [MCPServerDiagnostic(name: "poll-now", connected: true, toolCount: 1)]
            }
        )

        viewModel.startDiagnosticsPolling(interval: .seconds(60))
        try? await Task.sleep(for: .milliseconds(100))
        viewModel.stopDiagnosticsPolling()

        #expect(await refreshed.value())
        #expect(viewModel.mcpState == .healthy)
    }
}

private actor LockedFlag {
    private var didSet = false

    func set() {
        didSet = true
    }

    func value() -> Bool {
        didSet
    }
}
