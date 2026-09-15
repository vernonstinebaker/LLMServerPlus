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

    private func makeServer(modelService: any ModelService) -> LLMServer {
        LLMServer(config: ServerConfig(port: 0), modelService: modelService, persist: { _ in })
    }

    @Test("loadRuntimeDiagnostics returns reachable when server is running")
    func loadRuntimeDiagnosticsReachableWhenServerUp() async throws {
        let service = MinimalModelService()
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let config = ServerConfig(port: port, modelsDirectory: "/models", listenHost: "127.0.0.1")
        let diagnostics = await MenuBarViewModel.loadRuntimeDiagnostics(config: config)

        #expect(diagnostics.endpointReachable)
    }

    @Test("loadRuntimeDiagnostics returns cache stats from live server")
    func loadRuntimeDiagnosticsReturnsCacheStats() async throws {
        let service = MinimalModelService()
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let config = ServerConfig(port: port, modelsDirectory: "/models", listenHost: "127.0.0.1")
        let diagnostics = await MenuBarViewModel.loadRuntimeDiagnostics(config: config, includeModels: true)

        #expect(diagnostics.endpointReachable)
        #expect(diagnostics.cacheStats == PrefixCacheStats(hits: 0, misses: 0, warmups: 0, invalidations: 0))
        #expect(diagnostics.localRuntime != nil)
        #expect(diagnostics.memory != nil)
        #expect(diagnostics.models != nil)
        #expect(diagnostics.benchmarks.status == .noResult)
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

    @Test("startDiagnosticsPolling updates endpointReachable against live server")
    @MainActor
    func pollingUpdatesEndpointReachable() async throws {
        let server = makeServer(modelService: MinimalModelService())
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

    @Test("scanModels fetches remote models from server")
    @MainActor
    func scanModelsFetchesRemoteModelsFromServer() async throws {
        let service = MinimalModelService(models: [
            ModelInfo(
                id: "mlx-community/llama-3.2-1b",
                name: "llama-3.2-1b",
                path: "/models/llama-3.2-1b",
                sizeBytes: 2_000_000_000
            )
        ])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let remote = LocalModelInfo(id: "Openrouter/gpt-4", name: "Openrouter/gpt-4", path: "", sizeBytes: 0)
        let store = InMemoryUITestAppStateStore(
            config: ServerConfig(
                port: port,
                modelsDirectory: "/models",
                listenHost: "127.0.0.1",
                providers: [.custom(name: "Openrouter", baseURL: "https://openrouter.ai/api/v1")]
            ),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            providerModelsFetcher: { _, _ in [remote] }
        )

        viewModel.scanModels()
        try await Task.sleep(for: .milliseconds(200))

        #expect(viewModel.discoveredRemoteModels.contains(remote))
    }

    @Test("scanModels fetches remote models for provider names that contain spaces")
    @MainActor
    func scanModelsFetchesSpacedProviderNamesFromServer() async throws {
        let remoteModel = ModelInfo(
            id: "Command Code/claude-sonnet-5",
            name: "claude-sonnet-5",
            path: "",
            sizeBytes: 0
        )
        let server = LLMServer(
            config: ServerConfig(port: 0),
            modelService: MinimalModelService(),
            remoteProviderLister: { name in
                name == "Command Code" ? [remoteModel] : []
            },
            persist: { _ in }
        )
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let store = InMemoryUITestAppStateStore(
            config: ServerConfig(
                port: port,
                modelsDirectory: "/models",
                listenHost: "127.0.0.1",
                providers: [.custom(name: "Command Code", baseURL: "https://api.commandcode.ai/provider/v1")]
            ),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) }
        )

        viewModel.scanModels()
        try await Task.sleep(for: .milliseconds(500))

        #expect(viewModel.discoveredRemoteModels.contains { $0.id == "Command Code/claude-sonnet-5" })
        #expect(viewModel.discoveredRemoteModels.contains { $0.provider == "Command Code" })
    }

    @Test("scanModels fetches from server")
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
        let server = makeServer(modelService: service)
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

    @Test("upsertProvider surfaces a failed live mutation and rolls back disk")
    @MainActor
    func upsertProviderSurfacesFailedLiveMutation() async throws {
        let store = InMemoryUITestAppStateStore(
            config: ServerConfig(port: 0, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
            // The server died between the reachability poll and the mutation:
            // the change must not silently look successful.
            configMutator: { _ in throw URLError(.cannotConnectToHost) }
        )
        await viewModel.refreshDiagnostics()

        do {
            try await viewModel.upsertProvider(
                name: "xiaome",
                baseURL: "https://token-plan-cn.xiaomimimo.com/v1",
                apiKey: "test-key",
                env: [:],
                enabled: true
            )
            Issue.record("Expected the live mutation failure to surface")
        } catch is MenuBarViewModelError {
            // expected
        }

        #expect(!viewModel.config.providers.contains { $0.name == "xiaome" })
        #expect(try store.loadConfig().providers.allSatisfy { $0.name != "xiaome" })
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
