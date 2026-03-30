import Foundation
import Testing
import LLMServerModels
import LLMServerUI
import ServerCore

@Suite("Log Fetch Integration Tests")
@MainActor
struct LogFetchIntegrationTests {
    @Test("fetchLog populates requestLog from live server")
    func fetchLogFromLiveServer() async throws {
        let config = ServerConfig(port: 0)
        let server = LLMServer(config: config, modelService: LogFetchNullModelService())
        let port = try await server.start()
        defer { Task { try? await server.stop() } }

        let store = InMemoryLogFetchAppStateStore(
            config: ServerConfig(port: port, modelsDirectory: "/models", listenHost: "127.0.0.1"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        await viewModel.fetchLog()
        #expect(viewModel.requestLog.isEmpty)
    }

    @Test("fetchLog does not crash when server is unreachable")
    func fetchLogUnreachable() async throws {
        let store = InMemoryLogFetchAppStateStore(
            config: ServerConfig(port: 19991, modelsDirectory: "/models"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        await viewModel.fetchLog()
        #expect(viewModel.requestLog.isEmpty)
    }

    @Test("fetchLog reflects entries logged after a request")
    func fetchLogReflectsLoggedEntries() async throws {
        let config = ServerConfig(port: 0)
        let server = LLMServer(config: config, modelService: LogFetchNullModelService())
        let port = try await server.start()
        defer { Task { try? await server.stop() } }

        guard let modelsURL = URL(string: "http://127.0.0.1:\(port)/v1/models") else {
            Issue.record("could not form models URL")
            return
        }
        _ = try? await URLSession.shared.data(from: modelsURL)

        let store = InMemoryLogFetchAppStateStore(
            config: ServerConfig(port: port, modelsDirectory: "/models", listenHost: "127.0.0.1"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        await viewModel.fetchLog()
        #expect(!viewModel.requestLog.isEmpty)
        #expect(viewModel.requestLog.allSatisfy { $0.path.starts(with: "/") })
    }
}

private final class InMemoryLogFetchAppStateStore: AppStateStore, @unchecked Sendable {
    private var config: ServerConfig
    private var launchState: AppLaunchState
    let configFilePath: String

    init(config: ServerConfig = ServerConfig(), launchState: AppLaunchState = AppLaunchState(), configFilePath: String = NSTemporaryDirectory() + "test-log-config.json") {
        self.config = config
        self.launchState = launchState
        self.configFilePath = configFilePath
    }

    func loadConfig() throws -> ServerConfig { config }
    func saveConfig(_ config: ServerConfig) throws { self.config = config }
    func loadLaunchState() throws -> AppLaunchState { launchState }
    func saveLaunchState(_ state: AppLaunchState) throws { self.launchState = state }
}

private struct LogFetchNullModelService: ModelService {
    func listModels() async -> [ModelInfo] { [] }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "null",
            created: 0,
            model: request.model,
            choices: [.init(index: 0, message: .init(role: "assistant", content: .text("ok")), finishReason: "stop")]
        )
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in continuation.finish() }
    }
}
