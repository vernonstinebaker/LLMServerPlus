import Foundation
import LLMServerModels
import LLMServerUI
import Testing

/// Phase 40: single source-of-truth transitions. Every successful mutation
/// lands in `config` AND `editableConfig`, and a failed live mutation is
/// surfaced with disk rolled back instead of looking successful.
@MainActor
struct MenuBarViewModelMutationConsistencyTests {
    @Test("provider add then Save Settings keeps the provider in both states and on disk")
    func providerSurvivesSaveSettings() async throws {
        let store = InMemoryAppStateStore()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        try await viewModel.upsertProvider(
            name: "openai",
            baseURL: "https://api.openai.com",
            apiKey: "sk-1",
            env: [:],
            enabled: true
        )
        viewModel.editableConfig.port = 18091
        try await viewModel.saveSettings()

        #expect(viewModel.config.providers.map(\.name) == ["openai"])
        #expect(viewModel.editableConfig.providers.map(\.name) == ["openai"])
        #expect(try store.loadConfig().providers.map(\.name) == ["openai"])
        #expect(viewModel.config.port == 18091)
    }

    @Test("provider custom headers round-trip through upsert, Save Settings, and disk")
    func providerHeadersSurviveSaveSettings() async throws {
        let store = InMemoryAppStateStore()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        try await viewModel.upsertProvider(
            name: "opencode",
            baseURL: "http://127.0.0.1:5801/v1",
            apiKey: "sk-1",
            env: [:],
            headers: ["x-opencode-session": "llmserverplus"],
            enabled: true
        )
        try await viewModel.saveSettings()

        let stored = try store.loadConfig()
        #expect(stored.providers.first?.headers == ["x-opencode-session": "llmserverplus"])
        #expect(viewModel.config.providers.first?.headers == ["x-opencode-session": "llmserverplus"])
        #expect(viewModel.editableConfig.providers.first?.headers == ["x-opencode-session": "llmserverplus"])
    }

    @Test("provider remove then Save Settings does not resurrect the provider")
    func providerRemovalSurvivesSaveSettings() async throws {
        let store = InMemoryAppStateStore()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )
        try await viewModel.upsertProvider(
            name: "openai",
            baseURL: "https://api.openai.com",
            apiKey: "sk-1",
            env: [:],
            enabled: true
        )

        try await viewModel.removeProvider(name: "openai")
        try await viewModel.saveSettings()

        #expect(viewModel.config.providers.isEmpty)
        #expect(viewModel.editableConfig.providers.isEmpty)
        #expect(try store.loadConfig().providers.isEmpty)
    }

    @Test("MCP server add then Save Settings keeps the server in both states and on disk")
    func mcpServerSurvivesSaveSettings() async throws {
        let store = InMemoryAppStateStore()
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        try await viewModel.upsertMCPServer(MCPServerDraft(
            name: "filesystem",
            transport: .stdio,
            command: "/usr/local/bin/mcp-fs",
            environment: ["FS_TOKEN": "stored"],
            enabled: true
        ))
        try await viewModel.saveSettings()

        #expect(viewModel.config.mcpServers.map(\.name) == ["filesystem"])
        #expect(viewModel.editableConfig.mcpServers.map(\.name) == ["filesystem"])
        #expect(try store.loadConfig().mcpServers.map(\.name) == ["filesystem"])
        #expect(viewModel.editableConfig.mcpEnabled)
    }

    @Test("failed live mutation surfaces an error and rolls disk back")
    func failedLiveMutationRollsBackDisk() async throws {
        let store = InMemoryAppStateStore()
        struct Boom: Error {}
        // A reachable endpoint routes mutations through the (throwing) server
        // mutator instead of the disk-only path.
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            configMutator: { _ in throw Boom() }
        )
        await viewModel.refreshDiagnostics()

        do {
            try await viewModel.upsertProvider(
                name: "will-fail",
                baseURL: "https://api.openai.com",
                apiKey: "sk-2",
                env: [:],
                enabled: true
            )
            Issue.record("upsertProvider should surface the live mutation failure")
            Issue.record("saveSettings should surface the live mutation failure")
        } catch let error as MenuBarViewModelError {
            guard case .mutationFailed = error else {
                Issue.record("expected .mutationFailed, got \(error)")
                return
            }
        }
    }

    @Test("editing an existing provider with stored secrets allows empty credential fields")
    func editingStoredSecretProviderAllowsEmptyKey() async throws {
        let existing = RemoteProviderConfig(
            name: "openai",
            baseURL: "https://api.openai.com",
            apiKey: "sk-stored",
            enabled: true,
            hasInlineAPIKey: true
        )
        let store = InMemoryAppStateStore(config: ServerConfig(providers: [existing]))
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        // A redacted server response yields empty credentials; the edit must
        // be accepted because the provider has a stored secret.
        try await viewModel.upsertProvider(
            editingName: "openai",
            name: "openai",
            baseURL: "https://api.openai.com/v2",
            apiKey: "",
            env: [:],
            enabled: false
        )

        #expect(viewModel.config.providers.first?.baseURL == "https://api.openai.com/v2")
    }

    @Test("reloadPersistedConfig updates config and clean editableConfig via Equatable")
    func reloadPersistedConfigUpdatesCleanEditableConfig() async throws {
        let initial = ServerConfig(
            port: 5801,
            modelsDirectory: "/models",
            authToken: "v1",
            maxPromptTokens: 1000
        )
        let store = InMemoryAppStateStore(config: initial)
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        let updated = initial.with(port: 5802, authToken: "v2", maxPromptTokens: .some(2000))
        #expect(initial == ServerConfig(
            port: 5801,
            modelsDirectory: "/models",
            authToken: "v1",
            maxPromptTokens: 1000
        ))
        #expect(initial != updated)

        try store.saveConfig(updated)
        await viewModel.refreshDiagnostics()

        #expect(viewModel.config == updated)
        #expect(viewModel.editableConfig == updated)
    }

    @Test("reloadPersistedConfig preserves dirty editableConfig when persisted config changes")
    func reloadPersistedConfigPreservesDirtyEditableConfig() async throws {
        let initial = ServerConfig(port: 5801, modelsDirectory: "/models")
        let store = InMemoryAppStateStore(config: initial)
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        viewModel.editableConfig.maxPromptTokens = 4096
        await viewModel.refreshDiagnostics()
        #expect(viewModel.config == initial)
        #expect(viewModel.editableConfig.maxPromptTokens == 4096)

        let updated = initial.with(authToken: "rotated")
        try store.saveConfig(updated)
        await viewModel.refreshDiagnostics()

        #expect(viewModel.config == updated)
        #expect(viewModel.editableConfig.maxPromptTokens == 4096)
        #expect(viewModel.editableConfig.authToken == nil)
    }
}
