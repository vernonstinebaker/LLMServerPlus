import Foundation
import LLMServerModels
import ServerCore
import Testing

struct GeminiEndpointIntegrationTests {
    private func makeServerStopTask(_ server: LLMServer) -> Task<Void, Never> {
        Task {
            try? await server.stop()
        }
    }

    private func makeServer(modelService: any ModelService) -> LLMServer {
        LLMServer(config: ServerConfig(port: 0), modelService: modelService, persist: { _ in })
    }

    @Test("streaming generate content populates inference log context")
    func streamingGenerateContentPopulatesLogContext() async throws {
        let service = GeminiStreamingModelService()
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let streamURL = try #require(URL(
            string: "http://127.0.0.1:\(port)/v1/models/gemini-pro:streamGenerateContent"
        ))
        var streamReq = try URLRequest(url: streamURL)
        streamReq.httpMethod = "POST"
        streamReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        streamReq.httpBody = Data(#"{"contents":[{"role":"user","parts":[{"text":"Hello"}]}]}"#.utf8)
        _ = try? await URLSession.shared.data(for: streamReq)

        var logReq = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/log/inference")))
        logReq.httpMethod = "GET"
        let (logData, logResponse) = try await URLSession.shared.data(for: logReq)
        let http = try #require(logResponse as? HTTPURLResponse)
        #expect(http.statusCode == 200)

        let resp = try JSONCoding.decode(RequestLogResponse.self, from: logData)
        let entry = try #require(resp.entries.first { $0.path.hasSuffix("streamGenerateContent") })
        let ct = try #require(entry.completionTokens)
        #expect(ct > 0)
        let tps = try #require(entry.tokensPerSecond)
        #expect(tps > 0)
    }
}

private actor GeminiStreamingModelService: ModelService {
    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        throw GeminiStreamError.notImplemented
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let id = "test-stream"
        let model = request.model
        return AsyncThrowingStream { continuation in
            continuation.yield(OpenAIModels.ChatCompletionChunk(
                id: id, created: 0, model: model,
                choices: [.init(index: 0, delta: .init(content: "Hello"), finishReason: nil)]
            ))
            continuation.yield(OpenAIModels.ChatCompletionChunk(
                id: id, created: 0, model: model,
                choices: [.init(index: 0, delta: .init(), finishReason: "stop")],
                usage: .init(promptTokens: 10, completionTokens: 5, totalTokens: 15)
            ))
            continuation.finish()
        }
    }
}

private enum GeminiStreamError: Error { case notImplemented }
