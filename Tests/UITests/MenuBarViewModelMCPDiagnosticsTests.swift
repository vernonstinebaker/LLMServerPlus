import LLMServerModels
import LLMServerUI
import Testing

@MainActor
struct MenuBarViewModelMCPDiagnosticsTests {
    @Test("refreshMCPDiagnostics connects on first warm and uses cache afterward")
    func refreshMCPDiagnosticsWarmsOnceThenUsesCache() async {
        let config = makeConfig(servers: [
            MCPServerConfig(name: "srv", transport: .stdio, command: "/bin/true")
        ])
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let connectFlags = LockedBools()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() },
            mcpDiagnosticsFetcher: { _, connect in
                await connectFlags.append(connect)
                return [MCPServerDiagnostic(name: "srv", connected: true, toolCount: 2)]
            }
        )

        await viewModel.refreshMCPDiagnostics()
        await viewModel.refreshMCPDiagnostics()
        await viewModel.refreshMCPDiagnostics(forceConnect: true)

        #expect(await connectFlags.values() == [true, false, true])
        #expect(viewModel.mcpState == .healthy)
    }

    @Test("refreshDiagnostics does not clobber connected MCP diagnostics")
    func refreshDiagnosticsPreservesConnectedMCPDiagnostics() async {
        let config = makeConfig(servers: [
            MCPServerConfig(name: "cached-down", transport: .stdio, command: "/bin/true")
        ])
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

        await viewModel.refreshMCPDiagnostics(forceConnect: true)
        #expect(viewModel.mcpState == .healthy)

        await viewModel.refreshDiagnostics(includeModels: false)

        #expect(viewModel.mcpState == .healthy)
        #expect(viewModel.mcpDiagnostics.first?.connected == true)
        #expect(viewModel.mcpDiagnostics.first?.toolCount == 3)
    }

    @Test("cache poll after a connected fetch keeps tool names for disclosure")
    func cachePollPreservesConnectedToolNames() async {
        let config = makeConfig(servers: [
            MCPServerConfig(name: "webdav", transport: .stdio, command: "/bin/true")
        ])
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() },
            mcpDiagnosticsFetcher: { _, connect in
                if connect {
                    return [MCPServerDiagnostic(
                        name: "webdav",
                        connected: true,
                        toolCount: 2,
                        tools: [
                            MCPToolDescriptor(
                                name: "webdav_list",
                                description: "List files",
                                inputSchema: .object([:])
                            ),
                            MCPToolDescriptor(
                                name: "webdav_read",
                                description: "Read a file",
                                inputSchema: .object([:])
                            )
                        ]
                    )]
                }
                return [MCPServerDiagnostic(name: "webdav", connected: true, toolCount: 2)]
            }
        )

        await viewModel.refreshMCPDiagnostics(forceConnect: true)
        await viewModel.refreshMCPDiagnostics(forceConnect: false)

        #expect(viewModel.mcpDiagnostics.first?.toolCount == 2)
        #expect(viewModel.mcpDiagnostics.first?.tools.map(\.name) == [
            "webdav_list",
            "webdav_read"
        ])
    }

    @Test("polling warms MCP once then uses cache-only refreshes")
    func pollingUsesCacheAfterWarm() async {
        let config = makeConfig(servers: [
            MCPServerConfig(name: "poll-now", transport: .stdio, command: "/bin/true")
        ])
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let connectFlags = LockedBools()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            mcpDiagnosticsFetcher: { _, connect in
                await connectFlags.append(connect)
                return [MCPServerDiagnostic(name: "poll-now", connected: true, toolCount: 1)]
            }
        )

        await viewModel.refreshDiagnostics()
        viewModel.startDiagnosticsPolling(interval: .milliseconds(40))
        try? await Task.sleep(for: .milliseconds(150))
        viewModel.stopDiagnosticsPolling()

        let flags = await connectFlags.values()
        #expect(!flags.isEmpty)
        #expect(flags.first == true)
        #expect(flags.dropFirst().allSatisfy { !$0 })
        #expect(viewModel.mcpState == .healthy)
    }

    @Test("status panel release does not stop settings polling")
    func statusPanelReleaseKeepsSettingsPolling() {
        let config = makeConfig(servers: [
            MCPServerConfig(name: "owned", transport: .stdio, command: "/bin/true")
        ])
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            mcpDiagnosticsFetcher: { _, _ in
                [MCPServerDiagnostic(name: "owned", connected: true, toolCount: 1)]
            }
        )

        viewModel.setSettingsPolling(true, interval: .seconds(60))
        #expect(viewModel.isDiagnosticsPolling)

        viewModel.setStatusPanelPolling(true, interval: .seconds(60))
        viewModel.setStatusPanelPolling(false)
        #expect(viewModel.isDiagnosticsPolling)

        viewModel.setSettingsPolling(false)
        #expect(!viewModel.isDiagnosticsPolling)
    }

    @Test("in-flight MCP connect is not overwritten by a cache poll")
    func inFlightConnectWinsOverCachePoll() async {
        let config = makeConfig(servers: [
            MCPServerConfig(name: "race", transport: .stdio, command: "/bin/true")
        ])
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let gate = LockedGate()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() },
            mcpDiagnosticsFetcher: { _, connect in
                if connect {
                    await gate.wait()
                    return [MCPServerDiagnostic(name: "race", connected: true, toolCount: 9)]
                }
                return [MCPServerDiagnostic(name: "race", connected: false, toolCount: 0, lastError: "stale")]
            }
        )

        async let first: Void = viewModel.refreshMCPDiagnostics(forceConnect: true)
        try? await Task.sleep(for: .milliseconds(20))
        await viewModel.refreshMCPDiagnostics(forceConnect: false)
        await gate.open()
        await first

        #expect(viewModel.mcpDiagnostics.first?.connected == true)
        #expect(viewModel.mcpDiagnostics.first?.toolCount == 9)
        #expect(viewModel.mcpState == .healthy)
    }

    @Test("unreachable endpoint rewarms MCP on the next refresh")
    func unreachableEndpointRewarmsMCP() async {
        let config = makeConfig(servers: [
            MCPServerConfig(name: "srv", transport: .stdio, command: "/bin/true")
        ])
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let connectFlags = LockedBools()
        let reachable = LockedFlag()
        await reachable.set(true)
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in
                await RuntimeDiagnostics(endpointReachable: reachable.value())
            },
            mcpDiagnosticsFetcher: { _, connect in
                await connectFlags.append(connect)
                return [MCPServerDiagnostic(name: "srv", connected: connect, toolCount: connect ? 1 : 0)]
            }
        )

        await viewModel.refreshDiagnostics()
        await viewModel.refreshMCPDiagnostics()
        await reachable.set(false)
        await viewModel.refreshDiagnostics()
        await reachable.set(true)
        await viewModel.refreshDiagnostics()
        await viewModel.refreshMCPDiagnostics()

        #expect(await connectFlags.values() == [true, true])
        #expect(viewModel.mcpState == .healthy)
    }

    @Test("disabled MCP servers are excluded from diagnostics")
    func disabledMCPServersAreExcluded() async {
        let config = makeConfig(servers: [
            MCPServerConfig(name: "on", enabled: true, transport: .stdio, command: "/bin/true"),
            MCPServerConfig(name: "off", enabled: false, transport: .stdio, command: "/bin/false")
        ])
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let viewed = LockedStrings()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() },
            mcpDiagnosticsFetcher: { config, _ in
                let names = config.mcpServers.filter(\.enabled).map(\.name)
                await viewed.set(names)
                return names.map { MCPServerDiagnostic(name: $0, connected: true, toolCount: 1) }
            }
        )

        await viewModel.refreshMCPDiagnostics(forceConnect: true)

        #expect(await viewed.values() == ["on"])
        #expect(viewModel.mcpDiagnostics.map(\.name) == ["on"])
        #expect(viewModel.mcpState == .healthy)
    }
}

private func makeConfig(servers: [MCPServerConfig]) -> ServerConfig {
    ServerConfig(
        port: ServerConfig.defaultPort,
        modelsDirectory: "/models",
        mcpEnabled: true,
        mcpServers: servers
    )
}

private actor LockedBools {
    private var items: [Bool] = []

    func append(_ value: Bool) {
        items.append(value)
    }

    func values() -> [Bool] {
        items
    }

    func count() -> Int {
        items.count
    }
}

private actor LockedStrings {
    private var items: [String] = []

    func set(_ values: [String]) {
        items = values
    }

    func values() -> [String] {
        items
    }
}

private actor LockedFlag {
    private var isSet = false

    func set(_ value: Bool) {
        isSet = value
    }

    func value() -> Bool {
        isSet
    }
}

private actor LockedGate {
    private var isOpen = false

    func wait() async {
        while !isOpen {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    func open() {
        isOpen = true
    }
}
