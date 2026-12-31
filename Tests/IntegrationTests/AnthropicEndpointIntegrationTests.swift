import Foundation
import Inference
import LLMServerModels
import ServerCore
import Testing

struct AnthropicEndpointIntegrationTests {
    private func makeServerStopTask(_ server: LLMServer) -> Task<Void, Never> {
        Task {
            try? await server.stop()
        }
    }

    private func makeServer(modelService: any ModelService) -> LLMServer {
        LLMServer(config: ServerConfig(port: 0), modelService: modelService, persist: { _ in })
    }

    @Test("messages endpoint supports non-streaming anthropic requests")
    func messagesEndpointReturnsAnthropicResponse() async throws {
        let service = AnthropicEndpointModelService()
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/messages")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "mlx-community/test-model",
            maxTokens: 32,
            messages: [.init(role: "user", content: .text("Hello"))]
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(AnthropicModels.MessagesResponse.self, from: data)

        #expect(http.statusCode == 200)
        if case let .text(text)? = payload.content.first {
            #expect(text.text == "anthropic ok")
        } else {
            Issue.record("Expected Anthropic text block")
        }
    }

    @Test("messages endpoint supports streaming anthropic requests")
    func messagesEndpointStreaming() async throws {
        let service = AnthropicEndpointModelService()
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/messages")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "mlx-community/test-model",
            maxTokens: 32,
            messages: [.init(role: "user", content: .text("Hello"))],
            stream: true
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let body = try #require(String(data: data, encoding: .utf8))

        #expect(http.statusCode == 200)
        #expect(body.contains("content_block_delta"))
        #expect(body.contains("anthropic stream ok"))
        #expect(body.contains("message_stop"))
    }

    @Test("messages streaming endpoint forwards X-Request-Priority")
    func messagesStreamingForwardsPriorityHeader() async throws {
        let service = AnthropicEndpointModelService()
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/messages")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("high", forHTTPHeaderField: "X-Request-Priority")
        request.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "mlx-community/test-model",
            maxTokens: 32,
            messages: [.init(role: "user", content: .text("Hello"))],
            stream: true
        ))

        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)

        #expect(http.statusCode == 200)
        #expect(await service.lastPriority == .high)
    }

    @Test("messages endpoint translates tool_calls response to Anthropic tool_use blocks")
    func messagesEndpointToolCallsResponse() async throws {
        let service = AnthropicEndpointModelService(respondWithToolCalls: true)
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/messages")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "mlx-community/test-model",
            maxTokens: 32,
            messages: [.init(role: "user", content: .text("What's the weather?"))],
            tools: [AnthropicModels.ToolDefinition(
                name: "get_weather",
                description: "Get weather for a location",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object(["location": .object(["type": .string("string")])])
                ])
            )]
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(AnthropicModels.MessagesResponse.self, from: data)

        #expect(http.statusCode == 200)
        #expect(payload.stopReason == "tool_use")

        let toolUseBlock = payload.content.first { block in
            if case .toolUse = block {
                return true
            }
            return false
        }
        guard case let .toolUse(tu) = toolUseBlock else {
            Issue.record("Expected tool_use content block in response")
            return
        }
        #expect(tu.name == "get_weather")
        #expect(tu.id == "call_weather_123")
    }

    @Test("messages endpoint streams tool_use blocks")
    func messagesEndpointStreamingToolCalls() async throws {
        let service = AnthropicEndpointModelService(respondWithToolCalls: true)
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/messages")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "mlx-community/test-model",
            maxTokens: 32,
            messages: [.init(role: "user", content: .text("What's the weather?"))],
            stream: true
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let body = try #require(String(data: data, encoding: .utf8))

        #expect(http.statusCode == 200)
        #expect(body.contains("tool_use"))
        #expect(body.contains("input_json_delta"))
        #expect(body.contains("tool_use"))
        #expect(body.contains("message_stop"))
    }

    @Test("messages endpoint streaming populates inference log context")
    func messagesEndpointStreamingPopulatesLogContext() async throws {
        let service = AnthropicEndpointModelService()
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var streamReq = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/messages")))
        streamReq.httpMethod = "POST"
        streamReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        streamReq.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "mlx-community/test-model",
            maxTokens: 32,
            messages: [.init(role: "user", content: .text("Hello"))],
            stream: true
        ))
        _ = try? await URLSession.shared.data(for: streamReq)

        var logReq = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/log/inference")))
        logReq.httpMethod = "GET"
        let (logData, logResponse) = try await URLSession.shared.data(for: logReq)
        let http = try #require(logResponse as? HTTPURLResponse)
        #expect(http.statusCode == 200)

        let resp = try JSONCoding.decode(RequestLogResponse.self, from: logData)
        let entry = try #require(resp.entries.first { $0.path == "/messages" })
        #expect(entry.model == "mlx-community/test-model")
        #expect(entry.completionTokens == 3)
        let tps = try #require(entry.tokensPerSecond)
        #expect(tps > 0)
    }

    @Test("messages endpoint forwards anthropic top_k")
    func messagesEndpointForwardsTopK() async throws {
        let service = AnthropicEndpointModelService()
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let body = Data("""
        {
          "model": "mlx-community/test-model",
          "max_tokens": 32,
          "top_k": 23,
          "messages": [{"role": "user", "content": "Hello"}]
        }
        """.utf8)

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/messages")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)

        #expect(http.statusCode == 200)
        let lastRequest = await service.lastRequest
        #expect(lastRequest?.topK == 23)
        #expect(lastRequest?.minP == nil)
    }

    @Test("messages endpoint forwards X-Request-Priority")
    func messagesEndpointForwardsPriorityHeader() async throws {
        let service = AnthropicEndpointModelService()
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/messages")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("low", forHTTPHeaderField: "X-Request-Priority")
        request.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "mlx-community/test-model",
            maxTokens: 32,
            messages: [.init(role: "user", content: .text("Hello"))]
        ))

        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)

        #expect(http.statusCode == 200)
        #expect(await service.lastPriority == .low)
    }

    @Test("messages endpoint streams multi-chunk tool_calls with trailing usage")
    func messagesEndpointStreamingMultiChunkToolCallsAndUsage() async throws {
        let service = AnthropicEndpointModelService(multiChunkToolCalls: true)
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/messages")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "mlx-community/test-model",
            maxTokens: 32,
            messages: [.init(role: "user", content: .text("Weather?"))],
            stream: true
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let body = try #require(String(data: data, encoding: .utf8))
        #expect(http.statusCode == 200)

        let payloads = body.split(separator: "\n")
            .filter { $0.hasPrefix("data: ") && !$0.hasPrefix("data: [DONE]") }
            .map { String($0.dropFirst("data: ".count)) }
        let deltas = payloads.compactMap {
            try? JSONCoding.decode(AnthropicModels.StreamEvent.ContentBlockDeltaEvent.self, from: Data($0.utf8))
        }
        #expect(deltas.count == 1)
        #expect(deltas[0].delta.partialJson == #"{"location":"London"}"#)
        let messageDelta = try #require(payloads.compactMap {
            try? JSONCoding.decode(AnthropicModels.StreamEvent.MessageDeltaEvent.self, from: Data($0.utf8))
        }.first { $0.type == "message_delta" })
        #expect(messageDelta.delta.stopReason == "tool_use")
        #expect(messageDelta.usage?.inputTokens == 12)
        #expect(messageDelta.usage?.outputTokens == 7)

        var logReq = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/log/inference")))
        logReq.httpMethod = "GET"
        let (logData, _) = try await URLSession.shared.data(for: logReq)
        let logResp = try JSONCoding.decode(RequestLogResponse.self, from: logData)
        let entry = try #require(logResp.entries.first { $0.path == "/messages" })
        #expect(entry.promptTokens == 12)
        #expect(entry.completionTokens == 7)
    }

    @Test("messages endpoint returns 404 for modelNotFound in non-streaming and streaming paths")
    func messagesEndpointModelNotFoundReturns404() async throws {
        let service = AnthropicEndpointModelService(forcedError: MLXServiceError.modelNotFound("missing-model"))
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        for isStreaming in [false, true] {
            var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/messages")))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
                model: "missing-model",
                maxTokens: 32,
                messages: [.init(role: "user", content: .text("Hello"))],
                stream: isStreaming
            ))

            let (data, response) = try await URLSession.shared.data(for: request)
            let http = try #require(response as? HTTPURLResponse)
            let body = try #require(String(data: data, encoding: .utf8))
            #expect(http.statusCode == 404)
            #expect(body.contains("not_found_error"))
        }

        var logReq = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/log/inference")))
        logReq.httpMethod = "GET"
        let (logData, _) = try await URLSession.shared.data(for: logReq)
        let logResp = try JSONCoding.decode(RequestLogResponse.self, from: logData)
        let entries = logResp.entries.filter { $0.path == "/messages" }
        #expect(entries.count == 2)
        #expect(entries.allSatisfy { $0.statusCode == 404 })
    }
}

private actor AnthropicEndpointModelService: ModelService {
    let respondWithToolCalls: Bool
    let multiChunkToolCalls: Bool
    let forcedError: (any Error)?
    private(set) var lastRequest: OpenAIModels.ChatCompletionRequest?
    private(set) var lastPriority: RequestPriority?

    init(
        respondWithToolCalls: Bool = false,
        multiChunkToolCalls: Bool = false,
        forcedError: (any Error)? = nil
    ) {
        self.respondWithToolCalls = respondWithToolCalls
        self.multiChunkToolCalls = multiChunkToolCalls
        self.forcedError = forcedError
    }

    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        lastRequest = request
        lastPriority = priority
        if let forcedError {
            throw forcedError
        }
        if respondWithToolCalls {
            return OpenAIModels.ChatCompletionResponse(
                id: "anthropic-tool-response",
                created: 0,
                model: request.model,
                choices: [.init(
                    index: 0,
                    message: .init(role: "assistant", content: nil, toolCalls: [
                        OpenAIModels.ToolCall(
                            id: "call_weather_123",
                            function: OpenAIModels.FunctionCall(
                                name: "get_weather",
                                arguments: #"{"location":"London"}"#
                            )
                        )
                    ]),
                    finishReason: "tool_calls"
                )]
            )
        }
        return OpenAIModels.ChatCompletionResponse(
            id: "anthropic-endpoint-response",
            created: 0,
            model: request.model,
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("anthropic ok")),
                finishReason: "stop"
            )]
        )
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        try await completeChat(request: request, priority: .normal)
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        lastRequest = request
        lastPriority = priority
        if let forcedError {
            throw forcedError
        }
        if multiChunkToolCalls {
            return AsyncThrowingStream { continuation in
                continuation.yield(.init(
                    id: "s-multi",
                    created: 0,
                    model: request.model,
                    choices: [.init(index: 0, delta: .init(role: "assistant"))]
                ))
                continuation.yield(.init(
                    id: "s-multi",
                    created: 0,
                    model: request.model,
                    choices: [.init(index: 0, delta: .init(toolCalls: [
                        .init(
                            index: 0,
                            id: "call_weather_123",
                            function: .init(name: "get_weather", arguments: #"{"loc"#)
                        )
                    ]))]
                ))
                continuation.yield(.init(
                    id: "s-multi",
                    created: 0,
                    model: request.model,
                    choices: [.init(index: 0, delta: .init(toolCalls: [
                        .init(index: 0, id: "", function: .init(name: "", arguments: #"ation":"London"}"#))
                    ]))]
                ))
                continuation.yield(.init(
                    id: "s-multi",
                    created: 0,
                    model: request.model,
                    choices: [.init(index: 0, delta: .init(), finishReason: "tool_calls")]
                ))
                continuation.yield(.init(
                    id: "s-multi",
                    created: 0,
                    model: request.model,
                    choices: [],
                    usage: .init(promptTokens: 12, completionTokens: 7, totalTokens: 19)
                ))
                continuation.finish()
            }
        }
        if respondWithToolCalls {
            return AsyncThrowingStream { continuation in
                continuation.yield(.init(
                    id: "s1",
                    created: 0,
                    model: request.model,
                    choices: [.init(index: 0, delta: .init(role: "assistant"))]
                ))
                continuation.yield(.init(
                    id: "s1",
                    created: 0,
                    model: request.model,
                    choices: [.init(index: 0, delta: .init(toolCalls: [
                        OpenAIModels.ToolCall(
                            id: "call_weather_123",
                            function: OpenAIModels.FunctionCall(
                                name: "get_weather",
                                arguments: #"{"location":"London"}"#
                            )
                        )
                    ]))],
                    usage: .init(promptTokens: 10, completionTokens: 1, totalTokens: 11)
                ))
                continuation.finish()
            }
        }
        return AsyncThrowingStream { continuation in
            continuation.yield(.init(
                id: "anthropic-stream-1",
                created: 0,
                model: request.model,
                choices: [.init(index: 0, delta: .init(role: "assistant"))]
            ))
            continuation.yield(.init(
                id: "anthropic-stream-1",
                created: 0,
                model: request.model,
                choices: [.init(index: 0, delta: .init(content: "anthropic stream ok"))]
            ))
            continuation.yield(.init(
                id: "anthropic-stream-1",
                created: 0,
                model: request.model,
                choices: [.init(index: 0, delta: .init(), finishReason: "stop")],
                usage: .init(promptTokens: 10, completionTokens: 3, totalTokens: 13)
            ))
            continuation.finish()
        }
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request, priority: .normal)
    }
}
