import Foundation
import Inference
import LLMServerModels
import ServerCore
import Testing

struct OpenAIEndpointIntegrationTests {
    private func makeServerStopTask(_ server: LLMServer) -> Task<Void, Never> {
        Task {
            try? await server.stop()
        }
    }

    private func makeServer(modelService: any ModelService) -> LLMServer {
        LLMServer(config: ServerConfig(port: 0), modelService: modelService, persist: { _ in })
    }

    @Test("models endpoint returns model listing")
    func modelsEndpointReturnsListing() async throws {
        let service = EndpointModelService(models: [ModelInfo(
            id: "mlx-community/test-model",
            name: "test-model",
            path: "/tmp/model",
            sizeBytes: 1
        )])
        let server = makeServer(modelService: service)
        let port = try await server.start()

        let (data, response) = try await URLSession.shared
            .data(from: #require(URL(string: "http://127.0.0.1:\(port)/v1/models")))
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: data)

        #expect(http.statusCode == 200)
        #expect(payload.data.map(\.id) == ["mlx-community/test-model"])
        try await server.stop()
    }

    @Test("models endpoint exposes context_length when ModelInfo has it")
    func modelsEndpointExposesContextLength() async throws {
        let service = EndpointModelService(models: [
            ModelInfo(
                id: "openrouter/grok-4.3",
                name: "grok-4.3",
                path: "",
                sizeBytes: 0,
                contextLength: 131_072
            ),
            ModelInfo(id: "mlx-community/no-ctx", name: "no-ctx", path: "/x", sizeBytes: 1)
        ])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { Task { try? await server.stop() } }

        let (data, response) = try await URLSession.shared
            .data(from: #require(URL(string: "http://127.0.0.1:\(port)/v1/models")))
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: data)

        #expect(http.statusCode == 200)
        #expect(payload.data.count == 2)
        #expect(payload.data[0].id == "openrouter/grok-4.3")
        #expect(payload.data[0].contextLength == 131_072)
        #expect(payload.data[1].id == "mlx-community/no-ctx")
        #expect(payload.data[1].contextLength == nil)

        let raw = try #require(String(data: data, encoding: .utf8))
        #expect(raw.contains("\"context_length\":131072"))
        #expect(!raw.contains("\"context_length\":null"))
    }

    @Test("models endpoint exposes capability metadata")
    func modelsEndpointExposesCapabilities() async throws {
        let service = EndpointModelService(models: [ModelInfo(
            id: "mlx-community/qwen-vl",
            name: "qwen-vl",
            path: "/tmp/model",
            sizeBytes: 1,
            capabilities: .init(textGeneration: true, visionInput: true, toolCalling: true)
        )])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { Task { try? await server.stop() } }

        let (data, response) = try await URLSession.shared
            .data(from: #require(URL(string: "http://127.0.0.1:\(port)/v1/models")))
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: data)

        #expect(http.statusCode == 200)
        #expect(payload.data.first?.capabilities?.visionInput == true)
        #expect(payload.data.first?.capabilities?.toolCalling == true)
    }

    @Test("chat completions endpoint supports non-streaming")
    func chatCompletionsNonStreaming() async throws {
        let service = EndpointModelService(models: [])
        let server = makeServer(modelService: service)
        let port = try await server.start()

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "mlx-community/test-model",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: data)

        #expect(http.statusCode == 200)
        if case let .text(text) = payload.choices.first?.message.content {
            #expect(text == "integration ok")
        } else {
            Issue.record("Expected text response content")
        }
        try await server.stop()
    }

    @Test("chat completions endpoint forwards request-level draft controls")
    func chatCompletionsForwardsDraftControls() async throws {
        let service = EndpointModelService(models: [])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("""
        {"model":"mlx-community/target","messages":[{"role":"user","content":"Hi"}],"draft_model":"mlx-community/drafter","draft_strategy":"ddtree","block_size":4,"branching_budget":16}
        """.utf8)

        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let forwarded = await service.lastRequest

        #expect(http.statusCode == 200)
        #expect(forwarded?.draftModel == "mlx-community/drafter")
        #expect(forwarded?.draftStrategy == "ddtree")
        #expect(forwarded?.blockSize == 4)
        #expect(forwarded?.branchingBudget == 16)
    }

    @Test("runtime diagnostics endpoint returns speculative decoding state")
    func runtimeDiagnosticsEndpointReturnsSpeculativeState() async throws {
        let diagnostics = LocalRuntimeDiagnostics(
            backendIdentifier: "mlx",
            streamMode: .scopedNewStream,
            appliedWiredLimitMB: nil,
            speculativeProfile: .dflash,
            speculativeActive: true,
            activeDraftStrategy: "dflash",
            activeDrafterPath: "/models/org/drafter"
        )
        let service = EndpointModelService(models: [], runtimeDiagnostics: diagnostics)
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let (data, response) = try await URLSession.shared
            .data(from: #require(URL(string: "http://127.0.0.1:\(port)/v1/diagnostics/runtime")))
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(LocalRuntimeDiagnostics.self, from: data)

        #expect(http.statusCode == 200)
        #expect(payload == diagnostics)
    }

    @Test("chat completions endpoint supports streaming")
    func chatCompletionsStreaming() async throws {
        let service = EndpointModelService(models: [])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "mlx-community/test-model",
            messages: [.init(role: "user", content: .text("Hi"))],
            stream: true
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let body = try #require(String(data: data, encoding: .utf8))

        #expect(http.statusCode == 200)
        #expect(body.contains("stream ok"))
        #expect(body.contains("[DONE]"))
    }

    @Test("normalized streaming reports usage in the terminal chunk")
    func normalizedStreamingReportsUsage() async throws {
        let service = EndpointModelService(
            models: [],
            normalizedEvents: [
                .content("stream ok"),
                .finish(reason: "stop"),
                .usage(promptTokens: 4096, completionTokens: 128)
            ]
        )
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "mlx-community/test-model",
            messages: [.init(role: "user", content: .text("Hi"))],
            stream: true,
            includeReasoning: true
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let body = try #require(String(data: data, encoding: .utf8))

        #expect(http.statusCode == 200)
        #expect(body.contains("stream ok"))
        #expect(body.contains(#""prompt_tokens":4096"#))
        #expect(body.contains(#""completion_tokens":128"#))
    }

    @Test("LLMChat-shaped large-context stream returns headers and first data before client timeout")
    func llmChatShapedStreamingReturnsPromptly() async throws {
        let service = EndpointModelService(
            models: [],
            streamBehavior: .delayedFirstChunk(.milliseconds(200))
        )
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let conversationRecord = String(
            repeating: "Prior conversation record preserves tool and project context. ",
            count: 3500
        )
        let requestBody = try JSONSerialization.data(withJSONObject: [
            "model": "mlx-community/Qwen3.8-27B-4bit",
            "stream": true,
            "include_reasoning": false,
            "session_id": "llmchat-long-context-regression",
            "messages": [
                ["role": "system", "content": conversationRecord],
                ["role": "user", "content": "Summarize the benchmark result."]
            ],
            "tools": [[
                "type": "function",
                "function": [
                    "name": "workspace_search",
                    "description": "Search the current project workspace.",
                    "parameters": [
                        "type": "object",
                        "properties": ["query": ["type": "string"]],
                        "required": ["query"]
                    ]
                ]
            ]]
        ])
        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.timeoutInterval = 1
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = requestBody

        let started = ContinuousClock.now
        let (bytes, response) = try await URLSession(configuration: .ephemeral).bytes(for: request)
        let headerLatency = started.duration(to: .now)
        let http = try #require(response as? HTTPURLResponse)
        var firstLineBytes: [UInt8] = []
        for try await byte in bytes {
            if byte == 0x0A {
                break
            }
            firstLineBytes.append(byte)
        }
        let firstLine = String(bytes: firstLineBytes, encoding: .utf8) ?? ""
        let forwarded = await service.lastRequest

        #expect(http.statusCode == 200)
        #expect(http.value(forHTTPHeaderField: "Content-Type")?.contains("text/event-stream") == true)
        #expect(headerLatency < .seconds(1))
        #expect(firstLine.contains("data:"))
        #expect(forwarded?.sessionId == "llmchat-long-context-regression")
        #expect(forwarded?.messages.count == 2)
        #expect(forwarded?.tools?.count == 1)
    }

    @Test("LLMChat-shaped stream forwards model errors as SSE and terminates")
    func llmChatShapedStreamingForwardsErrors() async throws {
        let service = EndpointModelService(models: [], streamBehavior: .failure("synthetic stream failure"))
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("""
        {"model":"mlx-community/Qwen3.8-27B-4bit","stream":true,"session_id":"llmchat-error-regression","messages":[{"role":"system","content":"Synthetic long-context regression."},{"role":"user","content":"Continue."}]}
        """.utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let body = try #require(String(data: data, encoding: .utf8))

        #expect(http.statusCode == 200)
        #expect(body.contains("synthetic stream failure"))
        #expect(body.contains("[DONE]"))
    }

    @Test("chat completions streaming endpoint forwards X-Request-Priority")
    func chatCompletionsStreamingForwardsPriorityHeader() async throws {
        let service = EndpointModelService(models: [])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("low", forHTTPHeaderField: "X-Request-Priority")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "mlx-community/test-model",
            messages: [.init(role: "user", content: .text("Hi"))],
            stream: true
        ))

        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)

        #expect(http.statusCode == 200)
        #expect(await service.lastPriority == .low)
    }

    @Test("chat completions endpoint accepts string stop and JSON tool schema")
    func chatCompletionsAcceptsCompatibleRequestShapes() async throws {
        let service = EndpointModelService(models: [])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let body = Data("""
        {
          "model": "mlx-community/test-model",
          "messages": [{"role": "user", "content": "Hi"}],
          "stop": "DONE",
          "tools": [{
            "type": "function",
            "function": {
              "name": "lookup",
              "parameters": {
                "type": "object",
                "properties": {
                  "city": {"type": "string"}
                }
              }
            }
          }],
          "tool_choice": "auto"
        }
        """.utf8)

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: data)

        #expect(http.statusCode == 200)
        if case let .text(text) = payload.choices.first?.message.content {
            #expect(text == "integration ok")
        } else {
            Issue.record("Expected text response content")
        }
    }

    @Test("chat completions endpoint forwards session_id")
    func chatCompletionsForwardSessionID() async throws {
        let service = EndpointModelService(models: [])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let body = Data("""
        {
          "model": "mlx-community/test-model",
          "messages": [{"role": "user", "content": "Hi"}],
          "session_id": "bench-session"
        }
        """.utf8)

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)

        #expect(http.statusCode == 200)
        let lastRequest = await service.lastRequest
        #expect(lastRequest?.sessionId == "bench-session")
    }

    @Test("chat completions endpoint forwards session_id and user")
    func chatCompletionsForwardsUserAndSessionId() async throws {
        let service = EndpointModelService(models: [])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let body = Data("""
        {
          "model": "mlx-community/test-model",
          "messages": [{"role": "user", "content": "Hi"}],
          "session_id": "bench-session",
          "user": "bench-user"
        }
        """.utf8)

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)

        #expect(http.statusCode == 200)
        let lastRequest = await service.lastRequest
        #expect(lastRequest?.sessionId == "bench-session")
        #expect(lastRequest?.user == "bench-user")
    }

    @Test("cached tokens are surfaced when the backend reports them")
    func cachedTokensAreSurfacedWhenBackendReportsThem() async throws {
        let service = EndpointModelService(
            models: [],
            normalizedEvents: [
                .content("stream ok"),
                .finish(reason: "stop"),
                .usage(promptTokens: 4096, completionTokens: 128, cachedTokens: 1234)
            ]
        )
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "mlx-community/test-model",
            messages: [.init(role: "user", content: .text("Hi"))],
            stream: true,
            includeReasoning: true
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let body = try #require(String(data: data, encoding: .utf8))

        #expect(http.statusCode == 200)
        #expect(body.contains(#""prompt_tokens":4096"#))
        #expect(body.contains(#""cached_tokens":1234"#))
    }

    @Test("chat completions endpoint forwards top_k and min_p")
    func chatCompletionsForwardSamplingOverrides() async throws {
        let service = EndpointModelService(models: [])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let body = Data("""
        {
          "model": "mlx-community/test-model",
          "messages": [{"role": "user", "content": "Hi"}],
          "top_k": 29,
          "min_p": 0.18
        }
        """.utf8)

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)

        #expect(http.statusCode == 200)
        let lastRequest = await service.lastRequest
        #expect(lastRequest?.topK == 29)
        #expect(lastRequest?.minP == 0.18)
    }

    @Test("chat completions endpoint forwards X-Request-Priority")
    func chatCompletionsForwardPriorityHeader() async throws {
        let service = EndpointModelService(models: [])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("high", forHTTPHeaderField: "X-Request-Priority")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "mlx-community/test-model",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))

        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)

        #expect(http.statusCode == 200)
        #expect(await service.lastPriority == .high)
    }

    @Test("embeddings endpoint returns embeddings payload")
    func embeddingsEndpointReturnsPayload() async throws {
        let service = EndpointModelService(models: [])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/embeddings")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.EmbeddingRequest(
            model: "mlx-community/embed-model",
            input: .multiple(["hello", "world"]),
            encodingFormat: "float"
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(OpenAIModels.EmbeddingResponse.self, from: data)

        #expect(http.statusCode == 200)
        #expect(payload.model == "mlx-community/embed-model")
        #expect(payload.data.count == 2)
        #expect(await service.lastEmbeddingPriority == .normal)
    }

    @Test("embeddings endpoint forwards X-Request-Priority")
    func embeddingsEndpointForwardsPriorityHeader() async throws {
        let service = EndpointModelService(models: [])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/embeddings")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("high", forHTTPHeaderField: "X-Request-Priority")
        request.httpBody = try JSONCoding.encode(OpenAIModels.EmbeddingRequest(
            model: "mlx-community/embed-model",
            input: .single("hello")
        ))

        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)

        #expect(http.statusCode == 200)
        #expect(await service.lastEmbeddingPriority == .high)
    }

    @Test("distributed diagnostics endpoint returns diagnostics payload")
    func distributedDiagnosticsEndpointReturnsPayload() async throws {
        let service = EndpointModelService(models: [])
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let (data, response) = try await URLSession.shared
            .data(from: #require(URL(string: "http://127.0.0.1:\(port)/v1/diagnostics/distributed")))
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(DistributedInferenceDiagnostics.self, from: data)

        #expect(http.statusCode == 200)
        #expect(payload.effectiveMode == "local-only")
        #expect(payload.executionReady == false)
    }

    @Test("models diagnostics endpoint returns capability status")
    func modelsDiagnosticsEndpointReturnsPayload() async throws {
        let model = ModelInfo(
            id: "mlx-community/test-model",
            name: "test-model",
            path: "/models/test-model",
            sizeBytes: 1,
            capabilities: .init(visionInput: true)
        )
        let server = makeServer(modelService: EndpointModelService(models: [model]))
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let (data, response) = try await URLSession.shared
            .data(from: #require(URL(string: "http://127.0.0.1:\(port)/v1/diagnostics/models")))
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(ModelsDiagnostics.self, from: data)

        #expect(http.statusCode == 200)
        #expect(payload.models[0].status == .available)
        #expect(payload.models[0].model.capabilities.visionInput)
    }

    @Test("memory diagnostics endpoint returns typed memory details")
    func memoryDiagnosticsEndpointReturnsPayload() async throws {
        let server = makeServer(modelService: EndpointModelService(models: []))
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let (data, response) = try await URLSession.shared
            .data(from: #require(URL(string: "http://127.0.0.1:\(port)/v1/diagnostics/memory")))
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(MemoryDiagnostics.self, from: data)

        #expect(http.statusCode == 200)
        #expect(payload.physicalMemoryBytes > 0)
        #expect(payload.limitation.contains("not tracked"))
    }

    @Test("benchmark diagnostics endpoint explicitly reports no result")
    func benchmarkDiagnosticsEndpointReturnsNoResult() async throws {
        let server = makeServer(modelService: EndpointModelService(models: []))
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let (data, response) = try await URLSession.shared
            .data(from: #require(URL(string: "http://127.0.0.1:\(port)/v1/diagnostics/benchmarks")))
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(BenchmarkDiagnostics.self, from: data)

        #expect(http.statusCode == 200)
        #expect(payload.status == .noResult)
        #expect(payload.latest == nil)
    }
}

private enum EndpointStreamBehavior: Sendable {
    case immediate
    case delayedFirstChunk(Duration)
    case failure(String)
}

private actor EndpointModelService: ModelService {
    let models: [ModelInfo]
    let runtimeDiagnostics: LocalRuntimeDiagnostics
    let streamBehavior: EndpointStreamBehavior
    let normalizedEvents: [NormalizedStreamEvent]?
    let unknownModelFails: Bool
    private(set) var lastRequest: OpenAIModels.ChatCompletionRequest?
    private(set) var lastPriority: RequestPriority?
    private(set) var lastEmbeddingRequest: OpenAIModels.EmbeddingRequest?
    private(set) var lastEmbeddingPriority: RequestPriority?

    init(
        models: [ModelInfo],
        runtimeDiagnostics: LocalRuntimeDiagnostics = .init(
            backendIdentifier: "mlx",
            streamMode: .scopedNewStream,
            appliedWiredLimitMB: nil
        ),
        streamBehavior: EndpointStreamBehavior = .immediate,
        normalizedEvents: [NormalizedStreamEvent]? = nil,
        unknownModelFails: Bool = false
    ) {
        self.models = models
        self.runtimeDiagnostics = runtimeDiagnostics
        self.streamBehavior = streamBehavior
        self.normalizedEvents = normalizedEvents
        self.unknownModelFails = unknownModelFails
    }

    func listModels() async -> [ModelInfo] {
        models
    }

    func createEmbeddings(
        request: OpenAIModels.EmbeddingRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.EmbeddingResponse {
        lastEmbeddingRequest = request
        lastEmbeddingPriority = priority
        return OpenAIModels.EmbeddingResponse(
            data: request.input.values.indices.map { index in
                .init(embedding: [Float(index), Float(index + 1)], index: index)
            },
            model: request.model,
            usage: .init(
                promptTokens: request.input.values.count,
                completionTokens: 0,
                totalTokens: request.input.values.count
            )
        )
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        lastRequest = request
        lastPriority = priority
        if unknownModelFails, !models.contains(where: { $0.id == request.model }) {
            throw MLXServiceError.modelNotFound(request.model)
        }
        return OpenAIModels.ChatCompletionResponse(
            id: "endpoint-response",
            created: 0,
            model: request.model,
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("integration ok")),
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
        let behavior = streamBehavior
        return AsyncThrowingStream { continuation in
            Task {
                if case let .delayedFirstChunk(delay) = behavior {
                    try? await Task.sleep(for: delay)
                }
                if case let .failure(message) = behavior {
                    continuation.finish(throwing: NSError(
                        domain: "EndpointModelService",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: message]
                    ))
                    return
                }
                continuation.yield(OpenAIModels.ChatCompletionChunk(
                    id: "chunk-1",
                    created: 0,
                    model: request.model,
                    choices: [.init(index: 0, delta: .init(role: "assistant"))]
                ))
                continuation.yield(OpenAIModels.ChatCompletionChunk(
                    id: "chunk-1",
                    created: 0,
                    model: request.model,
                    choices: [.init(index: 0, delta: .init(content: "stream ok"))]
                ))
                continuation.yield(OpenAIModels.ChatCompletionChunk(
                    id: "chunk-1",
                    created: 0,
                    model: request.model,
                    choices: [.init(index: 0, delta: .init(), finishReason: "stop")]
                ))
                continuation.finish()
            }
        }
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request, priority: .normal)
    }

    func streamNormalizedEvents(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        try await streamNormalizedEvents(request: request, priority: .normal)
    }

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        lastRequest = request
        lastPriority = priority
        let events = normalizedEvents ?? [.content("stream ok"), .finish(reason: "stop")]
        return AsyncThrowingStream { continuation in
            for event in events {
                continuation.yield(event)
            }
            continuation.finish()
        }
    }

    func localRuntimeDiagnostics() async -> LocalRuntimeDiagnostics {
        runtimeDiagnostics
    }

    func distributedInferenceDiagnostics() async -> DistributedInferenceDiagnostics {
        DistributedInferenceDiagnostics(
            configuredMode: .off,
            effectiveMode: "local-only",
            discoveryEnabled: false,
            staticPeerCount: 0,
            trustMode: .tofu,
            jacclAvailable: false,
            anyDistributedBackendAvailable: false,
            executionReady: false,
            recommendedAction: "disabled",
            notes: []
        )
    }
}

extension OpenAIEndpointIntegrationTests {
    @Test("chat completions returns 404 for an unknown model")
    func chatCompletionsReturns404ForUnknownModel() async throws {
        let service = EndpointModelService(models: [], unknownModelFails: true)
        let server = makeServer(modelService: service)
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "mlx-community/does-not-exist",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 404, "unknown models must map to 404, got \(http.statusCode)")
        let body = try #require(String(data: data, encoding: .utf8))
        #expect(body.contains("does-not-exist"), "the error names the missing model")
    }
}
