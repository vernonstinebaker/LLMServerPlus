import Foundation
import LLMServerModels
import LLMServerUI
import Testing

@MainActor
struct MenuBarViewModelMutationTests {
    @Test("applyMutation saves locally and skips configMutator when server is offline")
    func applyMutationSkipsMutatorWhenOffline() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let counter = MutationCounter()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: false) },
            configMutator: { config in
                await counter.increment()
                return config
            }
        )

        viewModel.editableConfig.port = 5901
        try await viewModel.saveSettings()

        #expect(await counter.value == 0)
        #expect(try store.loadConfig().port == 5901)
    }

    @Test("applyMutation calls configMutator and stores its result when server is reachable")
    func applyMutationCallsMutatorWhenOnline() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let counter = MutationCounter()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            configMutator: { config in
                await counter.increment()
                return config.with(port: 9999)
            }
        )
        await viewModel.refreshDiagnostics()

        viewModel.editableConfig.port = 5901
        try await viewModel.saveSettings()

        #expect(await counter.value == 1)
        #expect(viewModel.config.port == 9999)
        #expect(try store.loadConfig().port == 9999)
    }

    @Test("applyMutation persists locally even when configMutator throws")
    func applyMutationPersistsLocallyOnMutatorError() async throws {
        struct MutatorError: Error {}
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            configMutator: { _ in throw MutatorError() }
        )
        await viewModel.refreshDiagnostics()

        viewModel.editableConfig.port = 5901
        do {
            try await viewModel.saveSettings()
            Issue.record("Expected saveSettings to throw")
        } catch {
            #expect(error is MutatorError)
        }
        #expect(try store.loadConfig().port == 5901)
    }

    @Test("saveSettings throws MenuBarViewModelError.invalidPort for non-numeric port")
    func saveSettingsThrowsForNonNumericPort() async {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        viewModel.editableConfig.port = 0
        do {
            try await viewModel.saveSettings()
            Issue.record("Expected an error")
        } catch let error as MenuBarViewModelError {
            #expect(error == .invalidPort)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("saveSettings throws MenuBarViewModelError.invalidPort for out-of-range port")
    func saveSettingsThrowsForOutOfRangePort() async {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        viewModel.editableConfig.port = 99999
        do {
            try await viewModel.saveSettings()
            Issue.record("Expected an error")
        } catch let error as MenuBarViewModelError {
            #expect(error == .invalidPort)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("canToggleServer is false when isBusy is true")
    func canToggleServerFalseWhenBusy() {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        #expect(viewModel.canToggleServer)
        viewModel.setBusy(true)
        #expect(!viewModel.canToggleServer)
        viewModel.setBusy(false)
        #expect(viewModel.canToggleServer)
    }

    @Test("serverActionTitle is Start when stopped and Stop when running")
    func serverActionTitleReflectsState() async {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: false) }
        )
        #expect(viewModel.serverActionTitle == "Start")

        let running = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) }
        )
        await running.refreshDiagnostics()
        #expect(running.serverActionTitle == "Stop")
    }

    @Test("addProvider throws invalidProvider when name is empty")
    func addProviderThrowsWhenNameEmpty() async {
        let store = InMemoryAppStateStore(
            config: ServerConfig(),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        do {
            try await viewModel.upsertProvider(
                name: "",
                baseURL: "http://localhost/v1",
                apiKey: "key",
                env: [:],
                enabled: true
            )
            Issue.record("Expected an error")
        } catch let error as MenuBarViewModelError {
            #expect(error == .invalidProvider)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("addMCPServer throws invalidMCPServer when name is empty")
    func addMCPServerThrowsWhenNameEmpty() async {
        let store = InMemoryAppStateStore(
            config: ServerConfig(),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        do {
            try await viewModel.upsertMCPServer(
                name: "",
                transport: .stdio,
                command: "~/bin/tool",
                arguments: [],
                url: "",
                toolPrefix: "",
                environment: [:],
                enabled: true
            )
            Issue.record("Expected an error")
        } catch let error as MenuBarViewModelError {
            #expect(error == .invalidMCPServer)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("applyMutation propagates URLError.badServerResponse from configMutator on non-200 response")
    func applyMutationPropagatesBadServerResponse() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            configMutator: { _ in throw URLError(.badServerResponse) }
        )
        await viewModel.refreshDiagnostics()

        viewModel.editableConfig.port = 5901
        do {
            try await viewModel.saveSettings()
            Issue.record("Expected saveSettings to throw")
        } catch let error as URLError {
            #expect(error.code == .badServerResponse)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
        #expect(try store.loadConfig().port == 5901)
    }

    @Test("resetToDefaults clears lastError and restores default port")
    func resetToDefaultsClearsError() throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 9999),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        viewModel.lastError = "stale error"
        try viewModel.resetToDefaults()
        #expect(viewModel.lastError == nil)
        #expect(try store.loadConfig().port == ServerConfig.defaultPort)
    }

    @Test("scanModels falls back to filesystem when server is offline")
    func scanModelsFallsBackToFilesystem() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("mutation-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let modelDir = tmp.appendingPathComponent("local-model")
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        try Data().write(to: modelDir.appendingPathComponent("config.json"))

        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 19999, modelsDirectory: tmp.path),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: false) },
            serverModelsFetcher: { _, _ in (nil, nil) }
        )

        viewModel.scanModels()
        try await Task.sleep(for: .milliseconds(50))

        #expect(viewModel.discoveredLocalModels.map(\.name) == ["local-model"])
        #expect(viewModel.discoveredRemoteModels.isEmpty)
    }
}

private actor MutationCounter {
    private(set) var value = 0
    func increment() {
        value += 1
    }
}
