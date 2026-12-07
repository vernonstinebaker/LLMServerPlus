import Foundation
import LLMServerCLI
import LLMServerModels
import ServerCore
import Testing

struct ServerLifecycleTests {
    @Test("server starts and stops on ephemeral port")
    func serverStartsAndStops() async throws {
        let config = ServerConfig(port: 0)
        let server = LLMServer(config: config, modelService: IntegrationModelService(), persist: { _ in })

        let port = try await server.start()
        #expect(port > 0)
        #expect(await server.isRunning)

        try await server.stop()
        #expect(await !(server.isRunning))
    }

    @Test("authenticated non-public route rejects without token and accepts with token")
    func authenticatedRouteEnforcesToken() async throws {
        let config = ServerConfig(
            port: 0,
            authToken: "test-secret-key",
            trustLoopback: false
        )
        let server = LLMServer(config: config, modelService: IntegrationModelService(), persist: { _ in })

        let port = try await server.start()
        #expect(port > 0)

        try await Self.awaitLiveness(port: port)

        let settingsURL = try #require(URL(string: "http://127.0.0.1:\(port)/settings"))

        var unauthRequest = URLRequest(url: settingsURL)
        unauthRequest.timeoutInterval = 3
        let (_, unauthResponse) = try await URLSession.shared.data(for: unauthRequest)
        #expect((unauthResponse as? HTTPURLResponse)?.statusCode == 401)

        var authRequest = URLRequest(url: settingsURL)
        authRequest.timeoutInterval = 3
        authRequest.setValue("Bearer test-secret-key", forHTTPHeaderField: "Authorization")
        let (_, authResponse) = try await URLSession.shared.data(for: authRequest)
        #expect((authResponse as? HTTPURLResponse)?.statusCode == 200)

        try await server.stop()
        #expect(await !(server.isRunning))
    }

    @Test("external shutdown sends bearer authentication and closes the listener")
    func externalShutdownUsesConfiguredBearerToken() async throws {
        let config = ServerConfig(
            port: 0,
            authToken: "test-shutdown-token",
            trustLoopback: false
        )
        let server = LLMServer(
            config: config,
            modelService: IntegrationModelService(),
            persist: { _ in },
            processTerminator: {}
        )
        let port = try await server.start()

        #expect(await DetachedServerController.requestShutdown(config: config.with(port: port)))

        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline, await server.isRunning {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await !(server.isRunning))
        try await server.stop()
    }

    private static func awaitLiveness(port: Int) async throws {
        let url = try #require(URL(string: "http://127.0.0.1:\(port)/health"))
        var attempts = 0
        while attempts < 50 {
            var request = URLRequest(url: url)
            request.timeoutInterval = 1
            if
                let (_, response) = try? await URLSession.shared.data(for: request),
                (response as? HTTPURLResponse)?.statusCode == 200
            {
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
            attempts += 1
        }
        throw URLError(.timedOut)
    }
}

private struct IntegrationModelService: ModelService {
    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "integration-response",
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
