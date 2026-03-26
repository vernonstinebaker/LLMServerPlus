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
    func onboardingPersistsState() throws {
        let store = InMemoryAppStateStore()
        let viewModel = MenuBarViewModel(
            store: store,
            launchServer: { _ in },
            stopServerAction: {},
            openPath: { _ in },
            revealPath: { _ in },
            quitAction: {}
        )

        #expect(viewModel.needsOnboarding)
        try viewModel.completeOnboarding(modelsDirectory: "/tmp/models", port: "18080", expose: true)

        #expect(!viewModel.needsOnboarding)
        let config = try store.loadConfig()
        #expect(config.modelsDirectory == "/tmp/models")
        #expect(config.port == 18080)
        #expect(config.listenHost == "0.0.0.0")
    }

    @Test("settings save updates persisted config")
    func settingsSave() throws {
        let store = InMemoryAppStateStore(config: ServerConfig(port: 11434, modelsDirectory: "/a"), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            launchServer: { _ in },
            stopServerAction: {},
            openPath: { _ in },
            revealPath: { _ in },
            quitAction: {}
        )

        viewModel.editablePort = "18090"
        viewModel.editableModelsDirectory = "/b"
        viewModel.editableListenHost = "0.0.0.0"
        viewModel.editableMCPEnabled = true
        try viewModel.saveSettings()

        let config = try store.loadConfig()
        #expect(config.port == 18090)
        #expect(config.modelsDirectory == "/b")
        #expect(config.listenHost == "0.0.0.0")
        #expect(config.mcpEnabled)
    }

    @Test("provider management updates config")
    func providerManagement() throws {
        let providerName = "proxy-\(UUID().uuidString)"
        defer { try? Providers.ProviderKeychain.delete(for: providerName) }

        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            launchServer: { _ in },
            stopServerAction: {},
            openPath: { _ in },
            revealPath: { _ in },
            quitAction: {}
        )

        viewModel.editableProviderName = providerName
        viewModel.editableProviderURL = "http://localhost:8080/v1"
        viewModel.editableProviderKey = "secret"
        try viewModel.addProvider()
        #expect(try store.loadConfig().providers.contains { $0.name == providerName })

        try viewModel.removeProvider(name: providerName)
        #expect(!(try store.loadConfig().providers.contains { $0.name == providerName }))
    }

    @Test("mcp management updates config")
    func mcpManagement() throws {
        let store = InMemoryAppStateStore(config: ServerConfig(), launchState: .init(hasCompletedOnboarding: true))
        let viewModel = MenuBarViewModel(
            store: store,
            launchServer: { _ in },
            stopServerAction: {},
            openPath: { _ in },
            revealPath: { _ in },
            quitAction: {}
        )

        viewModel.editableMCPTransport = .stdio
        viewModel.editableMCPName = "webdav"
        viewModel.editableMCPCommand = "~/bin/webdav-mcp"
        try viewModel.addMCPServer()
        let config = try store.loadConfig()
        #expect(config.mcpEnabled)
        #expect(config.mcpServers.contains { $0.name == "webdav" && $0.command?.hasSuffix("/bin/webdav-mcp") == true })

        try viewModel.removeMCPServer(name: "webdav")
        #expect((try store.loadConfig().mcpServers).isEmpty)
    }

    @Test("start server invokes launcher with saved config")
    func startServerInvokesLauncher() async throws {
        let store = InMemoryAppStateStore(config: ServerConfig(port: 11434, modelsDirectory: "/models"), launchState: .init(hasCompletedOnboarding: true))
        let launched = LockedBox<ServerConfig?>(nil)
        let viewModel = MenuBarViewModel(
            store: store,
            processStatus: { _ in true },
            launchServer: { config in launched.set(config) },
            stopServerAction: {},
            openPath: { _ in },
            revealPath: { _ in },
            quitAction: {}
        )

        let state = ServerProcessState(pid: 999, host: "127.0.0.1", port: 11434, modelsDirectory: "/models")
        try state.save()
        defer { try? ServerProcessState.remove() }

        await viewModel.startServer()
        #expect(launched.value?.modelsDirectory == "/models")
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) {
        self.storage = value
    }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func set(_ value: Value) {
        lock.lock()
        storage = value
        lock.unlock()
    }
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
