import Foundation
import LLMServerModels
import LLMServerUI
import ServerCore
import Testing

@MainActor
struct LogFetchIntegrationTests {
    private func makeServerStopTask(_ server: LLMServer) -> Task<Void, Never> {
        Task {
            try? await server.stop()
        }
    }

    private func makeServer(config: ServerConfig, modelService: any ModelService) -> LLMServer {
        LLMServer(
            config: config,
            modelService: modelService,
            persist: { _ in },
            diskLoader: { config }
        )
    }

    @Test("fetchLog populates requestLog from live server")
    func fetchLogFromLiveServer() async throws {
        let config = ServerConfig(port: 0)
        let server = makeServer(config: config, modelService: LogFetchNullModelService())
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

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
    func fetchLogUnreachable() async {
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
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let server = makeServer(config: config, modelService: LogFetchNullModelService())
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        guard let completionsURL = URL(string: "http://127.0.0.1:\(port)/v1/chat/completions") else {
            Issue.record("could not form completions URL")
            return
        }
        var req = URLRequest(url: completionsURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(#"{"model":"log-test","messages":[{"role":"user","content":"hi"}]}"#.utf8)
        _ = try? await URLSession.shared.data(for: req)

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

    @Test("log endpoint returns bounded newest-first pages")
    func logEndpointPaginates() async throws {
        let server = makeServer(
            config: ServerConfig(port: 0, listenHost: "127.0.0.1"),
            modelService: LogFetchNullModelService()
        )
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        for _ in 0 ..< 3 {
            var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(#"{"model":"log-test","messages":[{"role":"user","content":"hi"}]}"#.utf8)
            _ = try? await URLSession.shared.data(for: request)
        }
        try await Task.sleep(for: .milliseconds(100))
        let firstURL = try #require(URL(string: "http://127.0.0.1:\(port)/log?limit=2"))
        let (firstData, firstResponse) = try await URLSession.shared.data(from: firstURL)
        #expect((firstResponse as? HTTPURLResponse)?.statusCode == 200)
        let first = try JSONCoding.decode(RequestLogResponse.self, from: firstData)
        #expect(first.entries.count == 2)
        let cursor = try #require(first.nextCursor)

        let nextURL = try #require(URL(string: "http://127.0.0.1:\(port)/log?limit=2&cursor=\(cursor)"))
        let (nextData, _) = try await URLSession.shared.data(from: nextURL)
        let next = try JSONCoding.decode(RequestLogResponse.self, from: nextData)
        #expect(next.entries.count == 1)
        #expect(next.nextCursor == nil)
    }

    @Test("log endpoint rejects an invalid page limit")
    func logEndpointRejectsInvalidLimit() async throws {
        let server = makeServer(
            config: ServerConfig(port: 0, listenHost: "127.0.0.1"),
            modelService: LogFetchNullModelService()
        )
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let url = try #require(URL(string: "http://127.0.0.1:\(port)/log?limit=0"))
        let (_, response) = try await URLSession.shared.data(from: url)
        #expect((response as? HTTPURLResponse)?.statusCode == 400)
    }

    @Test("chat completion response populates inference fields in log entry")
    func chatCompletionPopulatesInferenceFields() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let server = makeServer(config: config, modelService: InsightsCaptureModelService())
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var req = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(#"{"model":"insights-model","messages":[{"role":"user","content":"hi"}]}"#.utf8)
        _ = try? await URLSession.shared.data(for: req)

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

        let entry = viewModel.requestLog.first { $0.path.contains("chat/completions") }
        let inferenceEntry = viewModel.inferenceLog.first { $0.path.contains("chat/completions") }
        #expect(entry != nil)
        #expect(inferenceEntry != nil)
        #expect(entry?.model == "insights-model")
        #expect(inferenceEntry?.model == "insights-model")
        #expect(entry?.promptTokens == 10)
        #expect(entry?.completionTokens == 20)
        #expect(entry?.finishReason == "stop")
        #expect(entry?.tokensPerSecond != nil)
        #expect(entry?.statusCode == 200)
    }

    @Test("streaming chat completion populates inference fields in log entry")
    func streamingChatCompletionPopulatesInferenceFields() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let server = makeServer(config: config, modelService: InsightsStreamingModelService())
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var req = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(#"{"model":"stream-model","messages":[{"role":"user","content":"hi"}],"stream":true}"#.utf8)
        _ = try? await URLSession.shared.data(for: req)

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

        let entry = viewModel.requestLog.first { $0.path.contains("chat/completions") }
        let inferenceEntry = viewModel.inferenceLog.first { $0.path.contains("chat/completions") }
        #expect(entry != nil)
        #expect(inferenceEntry != nil)
        #expect(entry?.model == "stream-model")
        #expect(inferenceEntry?.model == "stream-model")
        #expect(entry?.promptTokens == 5)
        #expect(entry?.completionTokens == 3)
        #expect(entry?.statusCode == 200)
    }

    @Test("inference log excludes non-inference traffic")
    func inferenceLogExcludesNonInferenceTraffic() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let server = makeServer(config: config, modelService: InsightsCaptureModelService())
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var settingsReq = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/settings")))
        settingsReq.httpMethod = "PATCH"
        settingsReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        settingsReq.httpBody = Data(#"{"logLevel":"error"}"#.utf8)
        _ = try? await URLSession.shared.data(for: settingsReq)

        var req = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(#"{"model":"insights-model","messages":[{"role":"user","content":"hi"}]}"#.utf8)
        _ = try? await URLSession.shared.data(for: req)

        let store = InMemoryLogFetchAppStateStore(
            config: ServerConfig(port: port, modelsDirectory: "/models", listenHost: "127.0.0.1"),
            launchState: .init(hasCompletedOnboarding: true)
        )
        let viewModel = MenuBarViewModel(
            store: store,
            quitAction: {},
            diagnosticsProvider: { _ in RuntimeDiagnostics() }
        )

        for _ in 0 ..< 10 {
            await viewModel.fetchLog()
            if
                viewModel.requestLog.contains(where: { $0.path == "/settings" }),
                viewModel.inferenceLog.contains(where: { $0.path.contains("chat/completions") })
            {
                break
            }
            try? await Task.sleep(for: .milliseconds(25))
        }

        #expect(viewModel.requestLog.contains { $0.path == "/settings" })
        #expect(!viewModel.inferenceLog.contains { $0.path == "/settings" })
        #expect(viewModel.inferenceLog.contains { $0.path.contains("chat/completions") })
    }

    @Test("InsightsStats matches expected values after chat completions request")
    func insightsStatsMatchAfterChatCompletion() async throws {
        let config = ServerConfig(port: 0, listenHost: "127.0.0.1")
        let server = makeServer(config: config, modelService: InsightsCaptureModelService())
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var req = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(#"{"model":"insights-model","messages":[{"role":"user","content":"hi"}]}"#.utf8)
        _ = try? await URLSession.shared.data(for: req)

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

        let inferenceEntries = viewModel.requestLog.filter { $0.model != nil }
        let stats = InsightsStats(entries: inferenceEntries)
        #expect(stats.totalRequests == 1)
        #expect(stats.successCount == 1)
        #expect(stats.successRate == 100.0)
        #expect(stats.topModel == "insights-model")
        #expect(stats.topModelCount == 1)
        #expect(stats.totalPromptTokens == 10)
        #expect(stats.totalCompletionTokens == 20)
        #expect(stats.avgTokensPerSecond != nil)
        #expect(stats.trackingSince != nil)
    }
}

private final class InMemoryLogFetchAppStateStore: AppStateStore, @unchecked Sendable {
    private var config: ServerConfig
    private var launchState: AppLaunchState
    let configFilePath: String

    init(
        config: ServerConfig = ServerConfig(),
        launchState: AppLaunchState = AppLaunchState(),
        configFilePath: String = NSTemporaryDirectory() + "test-log-config.json"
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

private struct LogFetchNullModelService: ModelService {
    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "null",
            created: 0,
            model: request.model,
            choices: [.init(index: 0, message: .init(role: "assistant", content: .text("ok")), finishReason: "stop")]
        )
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in continuation.finish() }
    }
}

private struct InsightsCaptureModelService: ModelService {
    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "insights-test-id",
            created: 0,
            model: request.model,
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("hello")),
                finishReason: "stop"
            )],
            usage: .init(promptTokens: 10, completionTokens: 20, totalTokens: 30)
        )
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in continuation.finish() }
    }
}

private struct InsightsStreamingModelService: ModelService {
    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        throw StubServiceError.notImplemented
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let id = "chatcmpl-stream-test"
        let model = request.model
        return AsyncThrowingStream { continuation in
            continuation.yield(OpenAIModels.ChatCompletionChunk(
                id: id,
                created: 0,
                model: model,
                choices: [.init(index: 0, delta: .init(content: "hello"), finishReason: nil)]
            ))
            continuation.yield(OpenAIModels.ChatCompletionChunk(
                id: id,
                created: 0,
                model: model,
                choices: [.init(index: 0, delta: .init(), finishReason: "stop")],
                usage: .init(promptTokens: 5, completionTokens: 3, totalTokens: 8)
            ))
            continuation.finish()
        }
    }
}

private enum StubServiceError: Error { case notImplemented }
