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

    @Test("applyMutation surfaces a rejected live mutation and rolls disk back")
    func applyMutationSurfacesMutatorError() async throws {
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
            Issue.record("Expected the live mutation failure to surface")
        } catch let error as MenuBarViewModelError {
            guard case .mutationFailed = error else {
                Issue.record("expected .mutationFailed, got \(error)")
                return
            }
        }
        #expect(viewModel.config.port == 5801, "config stays at the live server's values")
        #expect(try store.loadConfig().port == 5801, "disk is rolled back to the live-consistent state")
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
            try await viewModel.upsertMCPServer(MCPServerDraft(
                name: "",
                transport: .stdio,
                command: "~/bin/tool",
                enabled: true
            ))
            Issue.record("Expected an error")
        } catch let error as MenuBarViewModelError {
            #expect(error == .invalidMCPServer)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("unreachable server keeps the disk-only save path")
    func diskOnlySaveWhenServerUnreachable() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 5801, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: false) },
            configMutator: { _ in
                Issue.record("mutator must not run when the endpoint is unreachable")
                return ServerConfig()
            }
        )
        await viewModel.refreshDiagnostics()

        viewModel.editableConfig.port = 5901
        try await viewModel.saveSettings()

        #expect(viewModel.config.port == 5901)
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

    @Test("moveProvider reorders providers and persists to store")
    func moveProviderReordersProviders() async throws {
        let providers = [
            RemoteProviderConfig.custom(name: "alpha", baseURL: "http://a"),
            RemoteProviderConfig.custom(name: "beta", baseURL: "http://b"),
            RemoteProviderConfig.custom(name: "gamma", baseURL: "http://c")
        ]
        let config = ServerConfig(port: 5801, modelsDirectory: "/models", providers: providers)
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        #expect(viewModel.config.providers.map(\.name) == ["alpha", "beta", "gamma"])

        viewModel.moveProvider(fromOffsets: [2], toOffset: 0)
        try await Task.sleep(for: .milliseconds(50))

        #expect(viewModel.config.providers.map(\.name) == ["gamma", "alpha", "beta"])
        #expect(try store.loadConfig().providers.map(\.name) == ["gamma", "alpha", "beta"])
    }

    @Test("moveProvider moves first element to end")
    func moveProviderFirstToEnd() async throws {
        let providers = [
            RemoteProviderConfig.custom(name: "alpha", baseURL: "http://a"),
            RemoteProviderConfig.custom(name: "beta", baseURL: "http://b"),
            RemoteProviderConfig.custom(name: "gamma", baseURL: "http://c")
        ]
        let config = ServerConfig(port: 5801, modelsDirectory: "/models", providers: providers)
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        viewModel.moveProvider(fromOffsets: [0], toOffset: 3)
        try await Task.sleep(for: .milliseconds(50))

        #expect(viewModel.config.providers.map(\.name) == ["beta", "gamma", "alpha"])
        #expect(try store.loadConfig().providers.map(\.name) == ["beta", "gamma", "alpha"])
    }

    @Test("moveProvider with single provider is a no-op")
    func moveProviderSingleNoOp() async throws {
        let providers = [
            RemoteProviderConfig.custom(name: "alpha", baseURL: "http://a")
        ]
        let config = ServerConfig(port: 5801, modelsDirectory: "/models", providers: providers)
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        viewModel.moveProvider(fromOffsets: [0], toOffset: 0)
        try await Task.sleep(for: .milliseconds(50))

        #expect(viewModel.config.providers.map(\.name) == ["alpha"])
        #expect(try store.loadConfig().providers.map(\.name) == ["alpha"])
    }

    @Test("moveProvider with empty providers is a no-op")
    func moveProviderEmptyNoOp() async throws {
        let config = ServerConfig(port: 5801, modelsDirectory: "/models", providers: [])
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        viewModel.moveProvider(fromOffsets: [], toOffset: 0)
        try await Task.sleep(for: .milliseconds(50))

        #expect(viewModel.config.providers.isEmpty)
        #expect(try store.loadConfig().providers.isEmpty)
    }

    @Test("moveProvider preserves provider properties after reorder")
    func moveProviderPreservesProperties() async throws {
        let providers = [
            RemoteProviderConfig.custom(name: "a", baseURL: "http://a/v1", apiKey: "key-a"),
            RemoteProviderConfig.custom(name: "b", baseURL: "http://b/v1", apiKey: "key-b")
        ]
        let config = ServerConfig(port: 5801, modelsDirectory: "/models", providers: providers)
        let store = InMemoryAppStateStore(config: config, launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        viewModel.moveProvider(fromOffsets: [0], toOffset: 2)
        try await Task.sleep(for: .milliseconds(50))

        let saved = try store.loadConfig().providers
        #expect(saved[0].name == "b")
        #expect(saved[0].baseURL == "http://b/v1")
        #expect(saved[0].apiKey == "key-b")
        #expect(saved[1].name == "a")
        #expect(saved[1].baseURL == "http://a/v1")
        #expect(saved[1].apiKey == "key-a")
    }

    @Test("scanModels falls back to filesystem when server is offline")
    func scanModelsFallsBackToFilesystem() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("mutation-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let modelDir = tmp.appendingPathComponent("org").appendingPathComponent("local-model")
        try TestModelFixture.writeValidModel(at: modelDir)

        let store = InMemoryAppStateStore(
            config: ServerConfig(port: 19999, modelsDirectory: tmp.path),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: false) },
            serverModelsFetcher: { _ in nil }
        )

        viewModel.scanModels()
        try await Task.sleep(for: .milliseconds(200))

        #expect(viewModel.discoveredLocalModels.map(\.name) == ["local-model"])
        #expect(viewModel.discoveredRemoteModels.isEmpty)
    }

    @Test("scanModels keeps remote models when local server fetch fails")
    func scanModelsKeepsRemoteWhenLocalFetchFails() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(
                port: 5801,
                modelsDirectory: "/models",
                providers: [.custom(name: "DeepSeek", baseURL: "https://api.deepseek.com")]
            ),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let remote = LocalModelInfo(
            id: "DeepSeek/deepseek-v4-pro",
            name: "DeepSeek/deepseek-v4-pro",
            path: "",
            sizeBytes: 0
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            serverModelsFetcher: { _ in nil },
            providerModelsFetcher: { _, _ in [remote] }
        )

        viewModel.scanModels()
        try await Task.sleep(for: .milliseconds(100))

        #expect(viewModel.discoveredRemoteModels == [remote])
    }

    @Test("scanModels applies local and remote independently")
    func scanModelsAppliesLocalAndRemoteIndependently() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(
                port: 5801,
                modelsDirectory: "/models",
                providers: [.custom(name: "Openrouter", baseURL: "https://openrouter.ai/api/v1")]
            ),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let local = LocalModelInfo(id: "org/local", name: "org/local", path: "/models/org/local", sizeBytes: 1)
        let remote = LocalModelInfo(id: "Openrouter/gpt-4", name: "Openrouter/gpt-4", path: "", sizeBytes: 0)
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            serverModelsFetcher: { _ in [local] },
            providerModelsFetcher: { _, _ in [remote] }
        )

        viewModel.scanModels()
        try await Task.sleep(for: .milliseconds(100))

        #expect(viewModel.discoveredLocalModels == [local])
        #expect(viewModel.discoveredRemoteModels == [remote])
    }

    @Test("scanModels loads remote providers progressively")
    func scanModelsLoadsRemoteProvidersProgressively() async throws {
        let store = InMemoryAppStateStore(
            config: ServerConfig(
                port: 5801,
                modelsDirectory: "/models",
                providers: [
                    .custom(name: "Fast", baseURL: "https://fast.example/v1"),
                    .custom(name: "Slow", baseURL: "https://slow.example/v1")
                ]
            ),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let fast = LocalModelInfo(id: "Fast/model-a", name: "Fast/model-a", path: "", sizeBytes: 0)
        let slow = LocalModelInfo(id: "Slow/model-b", name: "Slow/model-b", path: "", sizeBytes: 0)
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            serverModelsFetcher: { _ in [] },
            providerModelsFetcher: { _, providerName in
                if providerName == "Slow" {
                    try? await Task.sleep(for: .milliseconds(100))
                    return [slow]
                }
                return [fast]
            }
        )

        viewModel.scanModels()
        try await Task.sleep(for: .milliseconds(30))
        #expect(viewModel.discoveredRemoteModels.contains(fast))
        #expect(!viewModel.discoveredRemoteModels.contains(slow))

        try await Task.sleep(for: .milliseconds(150))
        #expect(viewModel.discoveredRemoteModels.contains(fast))
        #expect(viewModel.discoveredRemoteModels.contains(slow))
    }

    @Test("saveSettings keeps previous port and authToken available while configMutator runs")
    func saveSettingsPreservesPreviousConfigDuringMutator() async throws {
        let initial = ServerConfig(port: 5801, modelsDirectory: "/models", authToken: "old-token")
        let store = InMemoryAppStateStore(config: initial, launchState: .init(hasCompletedOnboarding: true))
        let capture = MutationCapture()
        let box = ViewModelBox()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            configMutator: { updated in
                let target = await MainActor.run { box.value?.config } ?? updated
                await capture.record(target: target, updated: updated)
                return updated.with(port: target.port)
            }
        )
        box.value = viewModel
        await viewModel.refreshDiagnostics()

        viewModel.editableConfig.port = 5901
        viewModel.editableConfig.authToken = "new-token"
        try await viewModel.saveSettings()

        let entries = await capture.entries
        #expect(entries.count == 1)
        let entry = try #require(entries.first)
        #expect(entry.target.port == 5801)
        #expect(entry.target.authToken == "old-token")
        #expect(entry.updated.port == 5901)
        #expect(entry.updated.authToken == "new-token")
        #expect(viewModel.config.port == 5801)
    }

    @Test("resetToDefaults routes through applyMutation when server is reachable")
    func resetToDefaultsRoutesThroughApplyMutationWhenOnline() async throws {
        let initial = ServerConfig(
            port: 9999,
            modelsDirectory: "/models",
            authToken: "old-token",
            logLevel: .debug
        )
        let store = InMemoryAppStateStore(config: initial, launchState: .init(hasCompletedOnboarding: true))
        let capture = MutationCapture()
        let box = ViewModelBox()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            configMutator: { updated in
                let target = await MainActor.run { box.value?.config } ?? updated
                await capture.record(target: target, updated: updated)
                return updated.with(port: target.port)
            }
        )
        box.value = viewModel
        await viewModel.refreshDiagnostics()
        viewModel.lastError = "stale"

        try viewModel.resetToDefaults()

        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if viewModel.config.logLevel == .info, viewModel.lastError == nil {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }

        let entries = await capture.entries
        #expect(entries.count == 1)
        let entry = try #require(entries.first)
        #expect(entry.target.port == 9999)
        #expect(entry.target.authToken == "old-token")
        #expect(entry.updated.port == ServerConfig.defaultPort)
        #expect(entry.updated.logLevel == .info)
        #expect(viewModel.config.port == 9999)
        #expect(viewModel.config.logLevel == .info)
        #expect(viewModel.editableConfig.logLevel == .info)
        #expect(try store.loadConfig().logLevel == .info)
        #expect(viewModel.lastError == nil)
    }

    @Test("resetToDefaults rolls back disk and preserves config when live mutation fails")
    func resetToDefaultsRollsBackDiskOnMutationFailure() async throws {
        struct MutatorError: Error {}
        let initial = ServerConfig(
            port: 9999,
            modelsDirectory: "/models",
            authToken: "old-token",
            logLevel: .debug
        )
        let store = InMemoryAppStateStore(config: initial, launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            configMutator: { _ in throw MutatorError() }
        )
        await viewModel.refreshDiagnostics()

        try viewModel.resetToDefaults()

        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if viewModel.lastError != nil {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(viewModel.lastError != nil)
        #expect(viewModel.config.port == 9999)
        #expect(viewModel.config.logLevel == .debug)
        #expect(viewModel.editableConfig.logLevel == .debug)
        #expect(try store.loadConfig().port == 9999)
        #expect(try store.loadConfig().logLevel == .debug)
    }
}

private actor MutationCounter {
    private(set) var value = 0
    func increment() {
        value += 1
    }
}

private actor MutationCapture {
    struct Entry: Sendable {
        let target: ServerConfig
        let updated: ServerConfig
    }

    private(set) var entries: [Entry] = []

    func record(target: ServerConfig, updated: ServerConfig) {
        entries.append(Entry(target: target, updated: updated))
    }
}

@MainActor
private final class ViewModelBox {
    weak var value: MenuBarViewModel?
}
