import AppKit
import Foundation
import Testing
import LLMServerCLI
import LLMServerModels
import LLMServerUI
import Providers

@Suite("Settings View Tests")
@MainActor
struct SettingsViewTests {
    @Test("SettingsTab has expected cases")
    func settingsTabCases() {
        let allCases = SettingsTab.allCases
        #expect(allCases.count == 3)
        #expect(allCases.contains(.server))
        #expect(allCases.contains(.providers))
        #expect(allCases.contains(.mcp))
    }

    @Test("SettingsTab icons are non-empty strings")
    func settingsTabIcons() {
        for tab in SettingsTab.allCases {
            #expect(!tab.icon.isEmpty)
        }
    }

    @Test("SettingsTab raw values match display names")
    func settingsTabRawValues() {
        #expect(SettingsTab.server.rawValue == "Server")
        #expect(SettingsTab.providers.rawValue == "Providers")
        #expect(SettingsTab.mcp.rawValue == "MCP")
    }

    @Test("SettingsTab descriptions are non-empty")
    func settingsTabDescriptions() {
        for tab in SettingsTab.allCases {
            #expect(!tab.description.isEmpty)
        }
    }
}

@Suite("Status Panel Tests")
@MainActor
struct StatusPanelTests {
    @Test("StatusPanelView can be created with viewModel and actions")
    func statusPanelCreation() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: ServerConfig.defaultPort, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            openPath: { _ in },
            revealPath: { _ in },
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        let actions = MockMenuBarActions()
        let _ = StatusPanelView(viewModel: viewModel, actions: actions)
    }

    @Test("ViewModel endpoint text formats correctly")
    func endpointTextFormat() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            openPath: { _ in },
            revealPath: { _ in },
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        #expect(viewModel.endpointText == "127.0.0.1:5801")
    }

    @Test("ViewModel reports stopped when no server process and no endpoint")
    func stoppedStatusWhenNoServer() async {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            processStatus: { _ in false },
            openPath: { _ in },
            revealPath: { _ in },
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: false) }
        )
        await viewModel.refreshDiagnostics()
        #expect(!viewModel.isServerAvailable)
        #expect(!viewModel.isRunning)
        #expect(viewModel.serverStatusText == "Stopped")
    }

    @Test("ViewModel reports available when endpoint reachable")
    func availableStatusWhenEndpointReachable() async {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            openPath: { _ in },
            revealPath: { _ in },
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) }
        )
        await viewModel.refreshDiagnostics()
        #expect(viewModel.isServerAvailable)
    }
}

@Suite("Menu Bar Action Protocol Tests")
@MainActor
struct MenuBarActionProtocolTests {
    @Test("MockMenuBarActions tracks settings and onboarding calls")
    func mockActionsTracking() {
        let actions = MockMenuBarActions()
        #expect(actions.settingsCallCount == 0)
        #expect(actions.onboardingCallCount == 0)

        actions.showSettings()
        #expect(actions.settingsCallCount == 1)

        actions.showOnboarding()
        #expect(actions.onboardingCallCount == 1)

        actions.showSettings()
        actions.showOnboarding()
        #expect(actions.settingsCallCount == 2)
        #expect(actions.onboardingCallCount == 2)
    }

    @Test("OnboardingView can be created with viewModel")
    func onboardingViewCreation() {
        let store = InMemoryAppStateStore()
        let viewModel = MenuBarViewModel(
            store: store,
            openPath: { _ in },
            revealPath: { _ in },
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        let _ = OnboardingView(viewModel: viewModel)
    }

    @Test("SettingsView can be created with viewModel")
    func settingsViewCreation() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            openPath: { _ in },
            revealPath: { _ in },
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        let _ = SettingsView(viewModel: viewModel)
    }
}

private final class MockMenuBarActions: MenuBarActionPerforming {
    var settingsCallCount = 0
    var onboardingCallCount = 0

    func startServerFromUI() {}
    func stopServerFromUI() {}
    func reloadServerFromUI() {}
    func showSettings() { settingsCallCount += 1 }
    func showOnboarding() { onboardingCallCount += 1 }
}

private final class InMemoryAppStateStore: AppStateStore, @unchecked Sendable {
    private var config: ServerConfig
    private var launchState: AppLaunchState

    init(config: ServerConfig = ServerConfig(), launchState: AppLaunchState = AppLaunchState()) {
        self.config = config
        self.launchState = launchState
    }

    func loadConfig() throws -> ServerConfig { config }
    func saveConfig(_ config: ServerConfig) throws { self.config = config }
    func loadLaunchState() throws -> AppLaunchState { launchState }
    func saveLaunchState(_ state: AppLaunchState) throws { self.launchState = state }
}
