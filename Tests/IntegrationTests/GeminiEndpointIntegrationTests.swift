import Foundation
import Inference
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
        var streamReq = URLRequest(url: streamURL)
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

    @Test("stream generate content endpoint forwards X-Request-Priority")
    func streamGenerateContentForwardsPriorityHeader() async throws {
        let service = GeminiStreamingModelService()
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let streamURL = try #require(URL(
            string: "http://127.0.0.1:\(port)/v1/models/gemini-pro:streamGenerateContent"
        ))
        var request = URLRequest(url: streamURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("low", forHTTPHeaderField: "X-Request-Priority")
        request.httpBody = Data(#"{"contents":[{"role":"user","parts":[{"text":"Hello"}]}]}"#.utf8)

        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)

        #expect(http.statusCode == 200)
        #expect(await service.lastPriority == .low)
    }

    @Test("generate content endpoint forwards X-Request-Priority")
    func generateContentForwardsPriorityHeader() async throws {
        let service = GeminiStreamingModelService()
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let url = try #require(URL(string: "http://127.0.0.1:\(port)/v1/models/gemini-pro:generateContent"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("high", forHTTPHeaderField: "X-Request-Priority")
        request.httpBody = Data(#"{"contents":[{"role":"user","parts":[{"text":"Hello"}]}]}"#.utf8)

        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)

        #expect(http.statusCode == 200)
        #expect(await service.lastPriority == .high)
    }

    @Test("gemini endpoints return 404 JSON error for modelNotFound")
    func geminiEndpointsModelNotFoundReturn404() async throws {
        let service = GeminiStreamingModelService(forcedError: MLXServiceError.modelNotFound("missing-gemini"))
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let paths = [
            "/v1/models/missing-gemini:generateContent",
            "/v1/models/missing-gemini:streamGenerateContent"
        ]
        for path in paths {
            let url = try #require(URL(string: "http://127.0.0.1:\(port)\(path)"))
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(#"{"contents":[{"role":"user","parts":[{"text":"Hello"}]}]}"#.utf8)

            let (data, response) = try await URLSession.shared.data(for: request)
            let http = try #require(response as? HTTPURLResponse)
            let body = try #require(String(data: data, encoding: .utf8))
            #expect(http.statusCode == 404)
            #expect(body.contains(#""code":404"#))
            #expect(body.contains(#""status":"NOT_FOUND""#))
        }

        var logReq = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/log/inference")))
        logReq.httpMethod = "GET"
        let (logData, _) = try await URLSession.shared.data(for: logReq)
        let logResp = try JSONCoding.decode(RequestLogResponse.self, from: logData)
        #expect(logResp.entries.count == 2)
        #expect(logResp.entries.allSatisfy { $0.statusCode == 404 })
    }

    @Test("stream generate content returns 500 JSON error on stream-open failure")
    func streamGenerateContentStreamOpenErrorReturns500() async throws {
        let service = GeminiStreamingModelService(forcedError: GeminiTestError.failed)
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let url = try #require(URL(string: "http://127.0.0.1:\(port)/v1/models/gemini-pro:streamGenerateContent"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"contents":[{"role":"user","parts":[{"text":"Hello"}]}]}"#.utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let body = try #require(String(data: data, encoding: .utf8))
        #expect(http.statusCode == 500)
        #expect(body.contains(#""code":500"#))
        #expect(body.contains(#""status":"INTERNAL""#))
    }

    @Test("stream generate content emits MAX_TOKENS and usageMetadata")
    func streamGenerateContentLengthAndUsageMetadata() async throws {
        let service = GeminiStreamingModelService(finishReason: "length")
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let url = try #require(URL(string: "http://127.0.0.1:\(port)/v1/models/gemini-pro:streamGenerateContent"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"contents":[{"role":"user","parts":[{"text":"Hello"}]}]}"#.utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let body = try #require(String(data: data, encoding: .utf8))
        #expect(http.statusCode == 200)

        let chunks = body.split(separator: "\n")
            .filter { $0.hasPrefix("data: ") && !$0.hasPrefix("data: [DONE]") }
            .compactMap { try? JSONCoding.decode(GeminiModels.StreamChunk.self, from: Data($0.dropFirst(6).utf8)) }
        let finalChunk = try #require(chunks.last)
        #expect(finalChunk.candidates?.first?.finishReason == "MAX_TOKENS")
        #expect(finalChunk.usageMetadata?.promptTokenCount == 10)
        #expect(finalChunk.usageMetadata?.candidatesTokenCount == 5)
        #expect(finalChunk.usageMetadata?.totalTokenCount == 15)
    }
}

private enum GeminiTestError: Error { case failed }

private actor GeminiStreamingModelService: ModelService {
    private(set) var lastPriority: RequestPriority?
    let forcedError: (any Error)?
    let finishReason: String

    init(forcedError: (any Error)? = nil, finishReason: String = "stop") {
        self.forcedError = forcedError
        self.finishReason = finishReason
    }

    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        lastPriority = priority
        if let forcedError {
            throw forcedError
        }
        return OpenAIModels.ChatCompletionResponse(
            id: "gemini-endpoint-response",
            created: 0,
            model: request.model,
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("gemini ok")),
                finishReason: "stop"
            )]
        )
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        try await completeChat(request: request, priority: .normal)
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        lastPriority = priority
        if let forcedError {
            throw forcedError
        }
        let id = "test-stream"
        let model = request.model
        let reason = finishReason
        return AsyncThrowingStream { continuation in
            continuation.yield(OpenAIModels.ChatCompletionChunk(
                id: id, created: 0, model: model,
                choices: [.init(index: 0, delta: .init(content: "Hello"), finishReason: nil)]
            ))
            continuation.yield(OpenAIModels.ChatCompletionChunk(
                id: id, created: 0, model: model,
                choices: [.init(index: 0, delta: .init(), finishReason: reason)],
                usage: .init(promptTokens: 10, completionTokens: 5, totalTokens: 15)
            ))
            continuation.finish()
        }
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request, priority: .normal)
    }
}
