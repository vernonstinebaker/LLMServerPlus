import Foundation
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

private actor EndpointModelService: ModelService {
    let models: [ModelInfo]
    let runtimeDiagnostics: LocalRuntimeDiagnostics
    private(set) var lastRequest: OpenAIModels.ChatCompletionRequest?
    private(set) var lastPriority: RequestPriority?
    private(set) var lastEmbeddingRequest: OpenAIModels.EmbeddingRequest?
    private(set) var lastEmbeddingPriority: RequestPriority?

    init(models: [ModelInfo], runtimeDiagnostics: LocalRuntimeDiagnostics = .init(
        backendIdentifier: "mlx",
        streamMode: .scopedNewStream,
        appliedWiredLimitMB: nil
    )) {
        self.models = models
        self.runtimeDiagnostics = runtimeDiagnostics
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
        return AsyncThrowingStream { continuation in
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

    func streamChat(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        try await streamChat(request: request, priority: .normal)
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
