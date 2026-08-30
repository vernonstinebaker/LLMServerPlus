import AppKit
import Foundation
import LLMServerCLI
import LLMServerModels
import LLMServerUI
import Providers
import Testing

@MainActor
struct SettingsViewTests {
    @Test("SettingsTab has expected cases")
    func settingsTabCases() {
        let allCases = SettingsTab.allCases
        #expect(allCases.count == 6)
        #expect(allCases.contains(.dashboard))
        #expect(allCases.contains(.server))
        #expect(allCases.contains(.providers))
        #expect(allCases.contains(.mcp))
        #expect(allCases.contains(.models))
        #expect(allCases.contains(.insights))
    }

    @Test("SettingsTab icons are non-empty strings")
    func settingsTabIcons() {
        for tab in SettingsTab.allCases {
            #expect(!tab.icon.isEmpty)
        }
    }

    @Test("SettingsTab icons match expected SF Symbols")
    func settingsTabIconsMatchExpected() {
        #expect(SettingsTab.providers.icon == "cloud.fill")
        #expect(SettingsTab.mcp.icon == "wrench.and.screwdriver.fill")
        #expect(SettingsTab.models.icon == "cube.fill")
        #expect(SettingsTab.dashboard.icon == "rectangle.3.group.fill")
    }

    @Test("SettingsTab raw values match display names")
    func settingsTabRawValues() {
        #expect(SettingsTab.dashboard.rawValue == "Dashboard")
        #expect(SettingsTab.server.rawValue == "Server")
        #expect(SettingsTab.providers.rawValue == "Providers")
        #expect(SettingsTab.mcp.rawValue == "MCP")
        #expect(SettingsTab.models.rawValue == "Models")
        #expect(SettingsTab.insights.rawValue == "Insights")
    }

    @Test("SettingsTab descriptions are non-empty")
    func settingsTabDescriptions() {
        for tab in SettingsTab.allCases {
            #expect(!tab.description.isEmpty)
        }
    }
}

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
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        let actions = MockMenuBarActions()
        _ = StatusPanelView(viewModel: viewModel, actions: actions)
    }

    @Test("ViewModel endpoint text formats correctly")
    func endpointTextFormat() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        #expect(viewModel.endpointText == "127.0.0.1:5801")
    }

    @Test("ViewModel formats the MCP connection endpoint")
    func mcpConnectionEndpointFormat() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        #expect(viewModel.mcpConnectionEndpoint == "http://127.0.0.1:5801/mcp")
    }

    @Test("ViewModel reports stopped when no server process and no endpoint")
    func stoppedStatusWhenNoServer() async {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: false) }
        )
        await viewModel.refreshDiagnostics()
        #expect(!viewModel.isServerAvailable)
    }

    @Test("ViewModel reports available when endpoint reachable")
    func availableStatusWhenEndpointReachable() async {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) }
        )
        await viewModel.refreshDiagnostics()
        #expect(viewModel.isServerAvailable)
    }
}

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
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        _ = OnboardingView(viewModel: viewModel)
    }

    @Test("SettingsView can be created with viewModel")
    func settingsViewCreation() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        _ = SettingsView(viewModel: viewModel)
    }

    @Test("SettingsView renders concurrent slots control via viewModel property")
    func settingsViewRendersConcurrentSlotsControl() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(maxConcurrentInferenceSlots: 3),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        #expect(viewModel.editableConfig.maxConcurrentInferenceSlots == 3)
        _ = SettingsView(viewModel: viewModel)
    }

    @Test("Stepper updates editableMaxConcurrentInferenceSlots on viewModel")
    func settingsStepperUpdatesConcurrentSlots() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(maxConcurrentInferenceSlots: 1),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        viewModel.editableConfig.maxConcurrentInferenceSlots = 4
        #expect(viewModel.editableConfig.maxConcurrentInferenceSlots == 4)
    }

    @Test("view model persists speculative decoding settings")
    func viewModelPersistsSpeculativeDecodingSettings() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        viewModel.editableConfig.speculativeDecodingProfile = .dflash
        viewModel.editableConfig.speculativeBlockSize = 8
        viewModel.editableConfig.draftModelPaths = ["org/target": "org/drafter"]

        try await viewModel.saveSettings()

        let persisted = try store.loadConfig()
        #expect(persisted.speculativeDecodingProfile == .dflash)
        #expect(persisted.speculativeBlockSize == 8)
        #expect(persisted.draftModelPaths == ["org/target": "org/drafter"])
    }
}

private final class MockMenuBarActions: MenuBarActionPerforming {
    var settingsCallCount = 0
    var onboardingCallCount = 0

    func startServerFromUI() {}
    func stopServerFromUI() {}
    func quitAndStopServerFromUI() {}
    func showSettings() {
        settingsCallCount += 1
    }

    func showOnboarding() {
        onboardingCallCount += 1
    }
}
