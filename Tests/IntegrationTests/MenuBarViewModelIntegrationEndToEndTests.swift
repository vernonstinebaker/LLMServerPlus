import Foundation
import LLMServerModels
import LLMServerUI
import ServerCore
import Testing

struct MenuBarViewModelIntegrationEndToEndTests {
    private func makeServerStopTask(_ server: LLMServer) -> Task<Void, Never> {
        Task {
            try? await server.stop()
        }
    }

    @Test("loadRuntimeDiagnostics returns reachable when server is running")
    func loadRuntimeDiagnosticsReachableWhenServerUp() async throws {
        let service = MinimalModelService()
        let server = LLMServer(config: ServerConfig(port: 0), modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let config = ServerConfig(port: port, modelsDirectory: "/models", listenHost: "127.0.0.1")
        let diagnostics = await MenuBarViewModel.loadRuntimeDiagnostics(config: config)

        #expect(diagnostics.endpointReachable)
    }

    @Test("loadRuntimeDiagnostics returns cache stats from live server")
    func loadRuntimeDiagnosticsReturnsCacheStats() async throws {
        let service = MinimalModelService()
        let server = LLMServer(config: ServerConfig(port: 0), modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let config = ServerConfig(port: port, modelsDirectory: "/models", listenHost: "127.0.0.1")
        let diagnostics = await MenuBarViewModel.loadRuntimeDiagnostics(config: config)

        #expect(diagnostics.endpointReachable)
        #expect(diagnostics.cacheStats == PrefixCacheStats(hits: 0, misses: 0, warmups: 0, invalidations: 0))
    }

    @Test("loadRuntimeDiagnostics returns unreachable when no server running")
    func loadRuntimeDiagnosticsUnreachableWhenServerDown() async {
        let config = ServerConfig(port: 19999, modelsDirectory: "/models", listenHost: "127.0.0.1")
        let diagnostics = await MenuBarViewModel.loadRuntimeDiagnostics(config: config)
        #expect(!diagnostics.endpointReachable)
        #expect(diagnostics.cacheStats == PrefixCacheStats())
    }

    @Test("loadRuntimeDiagnostics marks providers unhealthy when endpoint unreachable")
    func loadRuntimeDiagnosticsProvidersUnhealthyWhenDown() async {
        let config = ServerConfig(
            port: 19998,
            modelsDirectory: "/models",
            listenHost: "127.0.0.1",
            providers: [.custom(name: "openrouter", baseURL: "https://openrouter.ai/api/v1")]
        )
        let diagnostics = await MenuBarViewModel.loadRuntimeDiagnostics(config: config)
        #expect(!diagnostics.endpointReachable)
        #expect(diagnostics.providerState == ServiceIndicatorState.unhealthy)
    }

    @Test("loadRuntimeDiagnostics marks provider healthy when /v1/models returns model with provider name prefix")
    func loadRuntimeDiagnosticsProviderHealthyWhenModelsPresent() async throws {
        let service = MinimalModelService(models: [
            ModelInfo(id: "openrouter/llama-3.2-1b", name: "llama-3.2-1b", path: "", sizeBytes: 0)
        ])
        let server = LLMServer(config: ServerConfig(port: 0), modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let config = ServerConfig(
            port: port,
            listenHost: "127.0.0.1",
            providers: [.custom(name: "openrouter", baseURL: "https://openrouter.ai/api/v1")]
        )
        let diagnostics = await MenuBarViewModel.loadRuntimeDiagnostics(config: config)

        #expect(diagnostics.providerState == .healthy)
        #expect(diagnostics.providerDetails.first?.state == .healthy)
    }

    @Test("loadRuntimeDiagnostics marks provider unhealthy when /v1/models returns no model with provider name prefix")
    func loadRuntimeDiagnosticsProviderUnhealthyWhenNoMatchingModels() async throws {
        let service = MinimalModelService(models: [
            ModelInfo(id: "other-provider/some-model", name: "some-model", path: "", sizeBytes: 0)
        ])
        let server = LLMServer(config: ServerConfig(port: 0), modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let config = ServerConfig(
            port: port,
            listenHost: "127.0.0.1",
            providers: [.custom(name: "openrouter", baseURL: "https://openrouter.ai/api/v1")]
        )
        let diagnostics = await MenuBarViewModel.loadRuntimeDiagnostics(config: config)

        #expect(diagnostics.providerState == .unhealthy)
        #expect(diagnostics.providerDetails.first?.state == .unhealthy)
    }

    @Test("startDiagnosticsPolling updates endpointReachable against live server")
    @MainActor
    func pollingUpdatesEndpointReachable() async throws {
        let server = LLMServer(config: ServerConfig(port: 0), modelService: MinimalModelService())
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let store = InMemoryUITestAppStateStore(
            config: ServerConfig(port: port, listenHost: "127.0.0.1"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(store: store, quitAction: {}, diagnosticsProvider: { config in
            await MenuBarViewModel.loadRuntimeDiagnostics(config: config)
        })

        viewModel.startDiagnosticsPolling(interval: .milliseconds(50))
        try await Task.sleep(for: .milliseconds(300))
        viewModel.stopDiagnosticsPolling()

        #expect(viewModel.endpointReachable)
    }

    @Test("stopDiagnosticsPolling prevents further provider refreshes")
    @MainActor
    func pollingStopsUpdatesAfterStop() {
        let store = InMemoryUITestAppStateStore(
            config: ServerConfig(port: 19990, listenHost: "127.0.0.1"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(store: store, quitAction: {}, diagnosticsProvider: { config in
            await MenuBarViewModel.loadRuntimeDiagnostics(config: config)
        })

        viewModel.startDiagnosticsPolling(interval: .milliseconds(30))
        #expect(viewModel.isPolling)
        viewModel.stopDiagnosticsPolling()
        #expect(!viewModel.isPolling)
    }

    @MainActor
    func scanModelsFetchesFromServer() async throws {
        let service = MinimalModelService(models: [
            ModelInfo(
                id: "mlx-community/llama-3.2-1b",
                name: "llama-3.2-1b",
                path: "/models/llama-3.2-1b",
                sizeBytes: 2_000_000_000
            )
        ])
        let server = LLMServer(config: ServerConfig(port: 0), modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let store = InMemoryUITestAppStateStore(
            config: ServerConfig(port: port, modelsDirectory: "/models", listenHost: "127.0.0.1"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) }
        )
        await viewModel.refreshDiagnostics()

        viewModel.scanModels()
        try await Task.sleep(for: .milliseconds(500))

        #expect(viewModel.discoveredLocalModels.contains { $0.name == "mlx-community/llama-3.2-1b" })
    }

    @Test("upsertProvider via ViewModel is reflected in live server GET /v1/providers")
    @MainActor
    func upsertProviderIsLiveInServer() async throws {
        let configHolder = E2EConfigHolder(ServerConfig(port: 0, modelsDirectory: "/models"))

        let server = LLMServer(
            config: ServerConfig(port: 0),
            modelService: MinimalModelService(),
            persist: { _ in },
            diskLoader: { configHolder.config }
        )
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let store = E2EConfigHolderStore(holder: configHolder)
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            configMutator: { config in
                guard let url = URL(string: "http://127.0.0.1:\(port)/settings") else {
                    throw URLError(.badURL)
                }
                var request = URLRequest(url: url, timeoutInterval: 15)
                request.httpMethod = "PUT"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let dto = SettingsDTO(from: config)
                request.httpBody = try JSONEncoder().encode(dto)
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                if let resultDTO = try? JSONDecoder().decode(SettingsDTO.self, from: data) {
                    return resultDTO.apply(to: config)
                }
                return config
            }
        )
        await viewModel.refreshDiagnostics()

        try await viewModel.upsertProvider(
            name: "xiaome",
            baseURL: "https://token-plan-cn.xiaomimimo.com/v1",
            apiKey: "test-key",
            env: [:],
            enabled: true
        )

        #expect(viewModel.config.providers.contains { $0.name == "xiaome" })

        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/providers") else {
            Issue.record("Could not form /v1/providers URL")
            return
        }
        let (data, _) = try await URLSession.shared.data(from: url)
        let providers = try JSONDecoder().decode([RemoteProviderConfig].self, from: data)
        #expect(providers.contains { $0.name == "xiaome" })
    }

    @Test("upsertProvider succeeds and updates viewModel.config even when configMutator throws")
    @MainActor
    func upsertProviderSucceedsWhenMutatorThrows() async throws {
        let store = InMemoryUITestAppStateStore(
            config: ServerConfig(port: 0, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            configMutator: { _ in throw URLError(.timedOut) }
        )
        await viewModel.refreshDiagnostics()

        try await viewModel.upsertProvider(
            name: "xiaome",
            baseURL: "https://token-plan-cn.xiaomimimo.com/v1",
            apiKey: "test-key",
            env: [:],
            enabled: true
        )

        #expect(viewModel.config.providers.contains { $0.name == "xiaome" })
        #expect(try store.loadConfig().providers.contains { $0.name == "xiaome" })
    }
}

private final class E2EConfigHolder: @unchecked Sendable {
    var config: ServerConfig
    init(_ config: ServerConfig) {
        self.config = config
    }
}

private final class E2EConfigHolderStore: AppStateStore, @unchecked Sendable {
    private let holder: E2EConfigHolder
    let configFilePath: String

    init(holder: E2EConfigHolder) {
        self.holder = holder
        configFilePath = NSTemporaryDirectory() + "e2e-provider-\(UUID().uuidString).json"
    }

    func loadConfig() throws -> ServerConfig {
        holder.config
    }

    func saveConfig(_ config: ServerConfig) throws {
        holder.config = config
    }

    func loadLaunchState() throws -> AppLaunchState {
        .init(hasCompletedOnboarding: true)
    }

    func saveLaunchState(_: AppLaunchState) throws {}
}

private actor MinimalModelService: ModelService {
    let models: [ModelInfo]

    init(models: [ModelInfo] = []) {
        self.models = models
    }

    func listModels() async -> [ModelInfo] {
        models
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "e2e-response",
            created: 0,
            model: request.model,
            choices: [.init(index: 0, message: .init(role: "assistant", content: .text("ok")), finishReason: "stop")]
        )
    }

    func streamChat(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        AsyncThrowingStream { continuation in continuation.finish() }
    }
}

private final class InMemoryUITestAppStateStore: AppStateStore, @unchecked Sendable {
    private var config: ServerConfig
    private var launchState: AppLaunchState
    let configFilePath: String

    init(
        config: ServerConfig,
        launchState: AppLaunchState,
        configFilePath: String = NSTemporaryDirectory() + "ui-e2e-config.json"
    ) {
        self.config = config
        self.launchState = launchState
        self.configFilePath = configFilePath
    }

    func loadConfig() throws -> ServerConfig {
        config
    }

    func saveConfig(_ config: ServerConfig) throws {
        self.config = config
    }

    func loadLaunchState() throws -> AppLaunchState {
        launchState
    }

    func saveLaunchState(_ state: AppLaunchState) throws {
        launchState = state
    }
}
