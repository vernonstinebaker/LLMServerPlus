import Foundation
import LLMServerModels
import Providers
import Testing

struct OpenAIProviderTests {
    @Test("completeChat forwards tool fields and response format")
    func completeChatForwardsRichRequestFields() async throws {
        let payloadBox = LockedData()
        let transport = TestHTTPTransport(
            dataHandler: { request in
                await payloadBox.set(request.httpBody)
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                let body = try JSONCoding.encode(OpenAIModels.ChatCompletionResponse(
                    id: "chatcmpl-1",
                    created: 0,
                    model: "gpt-4o",
                    choices: [.init(
                        index: 0,
                        message: .init(role: "assistant", content: .text("ok")),
                        finishReason: "stop"
                    )]
                ))
                return (body, response)
            },
            streamHandler: { _ in
                throw ProviderError.notImplemented
            }
        )

        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        _ = try await provider.completeChat(request: .init(
            model: "gpt-4o",
            messages: [.init(role: "user", content: .text("Hi"))],
            maxTokens: 100,
            temperature: 0.2,
            topP: 0.8,
            stream: false,
            stop: ["done"],
            tools: [.init(function: .init(name: "lookup"))],
            toolChoice: .specific(.init(function: .init(name: "lookup"))),
            responseFormat: .init(type: "json_object")
        ))

        let payload = try #require(await payloadBox.get())
        let json = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        let maxTokens = json["max_tokens"] as? Int
        #expect(json["tools"] != nil)
        #expect(json["tool_choice"] != nil)
        #expect(json["response_format"] != nil)
        #expect(maxTokens == 100)
    }

    @Test("pooledSession uses expected URLSessionConfiguration")
    func pooledSessionConfiguration() {
        let session = URLSession.makePooledSession()
        let config = session.configuration
        #expect(config.httpMaximumConnectionsPerHost == 20)
        #expect(config.timeoutIntervalForRequest == 120)
    }

    @Test("modelListSession uses isolated low-pressure URLSessionConfiguration")
    func modelListSessionConfiguration() {
        let session = URLSession.makeModelListSession()
        let config = session.configuration
        #expect(config.httpMaximumConnectionsPerHost == 2)
        #expect(config.timeoutIntervalForRequest == 30)
        #expect(config.timeoutIntervalForResource == 30)
        #expect(config.waitsForConnectivity == false)
        #expect(config.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
    }

    @Test("listModels uses model list transport while completeChat uses chat transport")
    func listModelsUsesSeparateTransportFromChat() async throws {
        let calls = LockedStrings()
        let chatTransport = TestHTTPTransport(
            dataHandler: { request in
                await calls.append("chat:\(request.url?.path ?? "")")
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                let body = try JSONCoding.encode(OpenAIModels.ChatCompletionResponse(
                    id: "chatcmpl-1",
                    created: 0,
                    model: "gpt-4o",
                    choices: [.init(
                        index: 0,
                        message: .init(role: "assistant", content: .text("ok")),
                        finishReason: "stop"
                    )]
                ))
                return (body, response)
            },
            streamHandler: { _ in
                throw ProviderError.notImplemented
            }
        )
        let modelListTransport = TestHTTPTransport(
            dataHandler: { request in
                await calls.append("models:\(request.url?.path ?? "")")
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                let body = try JSONCoding.encode(OpenAIModels.ModelsResponse(data: [
                    .init(id: "gpt-4o")
                ]))
                return (body, response)
            },
            streamHandler: { _ in
                throw ProviderError.notImplemented
            }
        )

        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "secret",
            transport: chatTransport,
            modelListTransport: modelListTransport
        )

        let models = try await provider.listModels()
        _ = try await provider.completeChat(request: .init(
            model: "gpt-4o",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))

        #expect(models.map(\.id) == ["openai/gpt-4o"])
        #expect(await calls.get() == ["models:/v1/models", "chat:/v1/chat/completions"])
    }

    @Test("listModels and chat use the configured coding-plan base without inserting v1")
    func listModelsUsesConfiguredCodingPlanBase() async throws {
        let calls = LockedStrings()
        let transport = TestHTTPTransport(
            dataHandler: { request in
                await calls.append(request.url?.absoluteString ?? "")
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                if request.url?.path.hasSuffix("/models") == true {
                    return try (JSONCoding.encode(OpenAIModels.ModelsResponse(data: [
                        .init(id: "glm-5.2")
                    ])), response)
                }
                return try (JSONCoding.encode(OpenAIModels.ChatCompletionResponse(
                    id: "chatcmpl-1",
                    created: 0,
                    model: "glm-5.2",
                    choices: [.init(
                        index: 0,
                        message: .init(role: "assistant", content: .text("ok")),
                        finishReason: "stop"
                    )]
                )), response)
            },
            streamHandler: { _ in
                throw ProviderError.notImplemented
            }
        )

        let provider = OpenAIProvider(
            baseURL: "https://api.z.ai/api/coding/paas/v4",
            apiKey: "secret",
            name: "z.AI",
            transport: transport
        )
        let models = try await provider.listModels()
        _ = try await provider.completeChat(request: .init(
            model: "glm-5.2",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))

        #expect(models.map(\.id) == ["z.AI/glm-5.2"])
        #expect(await calls.get() == [
            "https://api.z.ai/api/coding/paas/v4/models",
            "https://api.z.ai/api/coding/paas/v4/chat/completions"
        ])
    }

    @Test("listModels populates contextLength from upstream response")
    func listModelsPopulatesContextLength() async throws {
        let modelListTransport = TestHTTPTransport(
            dataHandler: { request in
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                let body = try JSONCoding.encode(OpenAIModels.ModelsResponse(data: [
                    .init(id: "grok-4.3", contextLength: 131_072),
                    .init(id: "llama-3", contextLength: 8192),
                    .init(id: "no-ctx-model")
                ]))
                return (body, response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "secret",
            transport: TestHTTPTransport(
                dataHandler: { _ in fatalError("chat transport should not be called in this test") },
                streamHandler: { _ in throw ProviderError.notImplemented }
            ),
            modelListTransport: modelListTransport
        )

        let models = try await provider.listModels()
        #expect(models.map(\.id) == ["openai/grok-4.3", "openai/llama-3", "openai/no-ctx-model"])
        #expect(models[0].contextLength == 131_072)
        #expect(models[1].contextLength == 8192)
        #expect(models[2].contextLength == nil)
    }

    @Test("completeChat sets Accept-Encoding gzip header")
    func completeChatSetsAcceptEncodingHeader() async throws {
        let headerBox = LockedData()
        let transport = TestHTTPTransport(
            dataHandler: { request in
                await headerBox.set(request.value(forHTTPHeaderField: "Accept-Encoding")?.data(using: .utf8))
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                let body = try JSONCoding.encode(OpenAIModels.ChatCompletionResponse(
                    id: "chatcmpl-1",
                    created: 0,
                    model: "gpt-4o",
                    choices: [.init(
                        index: 0,
                        message: .init(role: "assistant", content: .text("ok")),
                        finishReason: "stop"
                    )]
                ))
                return (body, response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )
        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        _ = try await provider.completeChat(request: .init(
            model: "gpt-4o",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))
        let headerData = try #require(await headerBox.get())
        let header = String(data: headerData, encoding: .utf8)
        #expect(header == "gzip")
    }

    @Test("streamNormalizedEvents emits reasoning event for reasoning_content delta")
    func streamNormalizedEventsEmitsReasoningForReasoningContent() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let lines = [
                    "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\",\"created\":0,\"model\":\"deepseek-r1\",\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":null,\"reasoning_content\":\"Let me think.\"},\"finish_reason\":null}]}",
                    "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\",\"created\":0,\"model\":\"deepseek-r1\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"42.\"},\"finish_reason\":null}]}",
                    "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\",\"created\":0,\"model\":\"deepseek-r1\",\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}",
                    "data: [DONE]"
                ]
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, response)
            }
        )

        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        let stream = try await provider.streamNormalizedEvents(request: .init(
            model: "deepseek-r1",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))
        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        #expect(events.contains(.reasoning("Let me think.")))
        #expect(events.contains(.content("42.")))
        #expect(events.contains(.finish(reason: "stop")))
    }

    @Test("streamNormalizedEvents emits content and finish for regular stream")
    func streamNormalizedEventsEmitsContentAndFinish() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let lines = [
                    "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\",\"created\":0,\"model\":\"gpt-4o\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"Hello\"},\"finish_reason\":null}]}",
                    "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\",\"created\":0,\"model\":\"gpt-4o\",\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}",
                    "data: [DONE]"
                ]
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, response)
            }
        )

        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        let stream = try await provider.streamNormalizedEvents(request: .init(
            model: "gpt-4o",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))
        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        #expect(events.contains(.content("Hello")))
        #expect(events.contains(.finish(reason: "stop")))
        #expect(!events.contains {
            if case .reasoning = $0 {
                true
            } else {
                false
            }
        })
    }

    @Test("Delta decodes reasoning_content field from raw JSON")
    func deltaDecodesReasoningContentField() throws {
        let rawDeltaJSON = Data("""
        {"role":"assistant","content":null,"reasoning_content":"Let me think step by step."}
        """.utf8)
        let delta = try JSONCoding.decode(OpenAIModels.Delta.self, from: rawDeltaJSON)
        #expect(delta.content == nil)
        #expect(delta.role == "assistant")
        #expect(delta.reasoningContent == "Let me think step by step.")
    }

    @Test("streamChat preserves reasoning_content in forwarded chunks")
    func streamChatPreservesReasoningContent() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let lines = [
                    "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\",\"created\":0,\"model\":\"deepseek-r1\",\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":null,\"reasoning_content\":\"Let me think.\"},\"finish_reason\":null}]}",
                    "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\",\"created\":0,\"model\":\"deepseek-r1\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"The answer is 42.\",\"reasoning_content\":null},\"finish_reason\":null}]}",
                    "data: [DONE]"
                ]
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, response)
            }
        )

        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        let stream = try await provider.streamChat(request: .init(
            model: "deepseek-r1",
            messages: [.init(role: "user", content: .text("What is 6*7?"))]
        ))
        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }

        // Reasoning chunk is preserved — not stripped
        let reasoningChunks = chunks.filter { $0.choices.first?.delta.reasoningContent != nil }
        #expect(reasoningChunks.count == 1)
        #expect(reasoningChunks.first?.choices.first?.delta.reasoningContent == "Let me think.")
        // Content chunk still arrives correctly
        let contentChunks = chunks.filter { $0.choices.first?.delta.content != nil }
        #expect(contentChunks.count == 1)
        #expect(contentChunks.first?.choices.first?.delta.content == "The answer is 42.")
    }

    @Test("streamChat decodes SSE chunks")
    func streamChatDecodesSSEChunks() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let lines = [
                    "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\",\"created\":0,\"model\":\"gpt-4o\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"Hello\"},\"finish_reason\":null}]}",
                    "data: [DONE]"
                ]
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, response)
            }
        )

        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        let stream = try await provider.streamChat(request: .init(
            model: "gpt-4o",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))
        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }

        #expect(chunks.count == 1)
        #expect(chunks.first?.choices.first?.delta.content == "Hello")
    }

    @Test("completeChat encodes include_reasoning in upstream request body when set")
    func completeChatEncodesIncludeReasoning() async throws {
        let payloadBox = LockedData()
        let transport = TestHTTPTransport(
            dataHandler: { request in
                await payloadBox.set(request.httpBody)
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                let body = try JSONCoding.encode(OpenAIModels.ChatCompletionResponse(
                    id: "chatcmpl-1",
                    created: 0,
                    model: "deepseek-r1",
                    choices: [.init(
                        index: 0,
                        message: .init(role: "assistant", content: .text("ok")),
                        finishReason: "stop"
                    )]
                ))
                return (body, response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )

        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        _ = try await provider.completeChat(request: .init(
            model: "deepseek-r1",
            messages: [.init(role: "user", content: .text("Hi"))],
            includeReasoning: true
        ))

        let payload = try #require(await payloadBox.get())
        let json = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        #expect(json["include_reasoning"] as? Bool == true)
    }

    @Test("streamChat and streamNormalizedEvents both preserve reasoning_content")
    func streamChatAndNormalizedBothPreserveReasoningContent() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let lines = [
                    "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\",\"created\":0,\"model\":\"deepseek-r1\",\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":null,\"reasoning_content\":\"Let me think.\"},\"finish_reason\":null}]}",
                    "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\",\"created\":0,\"model\":\"deepseek-r1\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"42.\"},\"finish_reason\":null}]}",
                    "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\",\"created\":0,\"model\":\"deepseek-r1\",\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}",
                    "data: [DONE]"
                ]
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, response)
            }
        )

        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        let req = OpenAIModels.ChatCompletionRequest(
            model: "deepseek-r1",
            messages: [.init(role: "user", content: .text("Hi"))]
        )

        let chatStream = try await provider.streamChat(request: req)
        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in chatStream {
            chunks.append(chunk)
        }
        // streamChat now preserves reasoning_content — not stripped
        #expect(chunks.contains { $0.choices.first?.delta.reasoningContent == "Let me think." })

        let normalizedStream = try await provider.streamNormalizedEvents(request: req)
        var events: [NormalizedStreamEvent] = []
        for try await event in normalizedStream {
            events.append(event)
        }
        #expect(events.contains(.reasoning("Let me think.")))
        #expect(events.contains(.content("42.")))
    }

    @Test("streamChat encodes include_reasoning in upstream request body when set")
    func streamChatEncodesIncludeReasoning() async throws {
        let payloadBox = LockedData()
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { request in
                await payloadBox.set(request.httpBody)
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    continuation.yield(Data("data: [DONE]".utf8))
                    continuation.finish()
                }
                return (stream, response)
            }
        )

        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        let stream = try await provider.streamChat(request: .init(
            model: "deepseek-r1",
            messages: [.init(role: "user", content: .text("Hi"))],
            includeReasoning: true
        ))
        for try await _ in stream {}

        let payload = try #require(await payloadBox.get())
        let json = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        #expect(json["include_reasoning"] as? Bool == true)
    }

    @Test("streamChat reasoning-only chunk carries reasoningContent and is not empty")
    func streamChatReasoningOnlyChunkCarriesReasoningContent() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let lines = [
                    "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\",\"created\":0,\"model\":\"kimi-k2\",\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":null,\"reasoning_content\":\"Thinking...\"},\"finish_reason\":null}]}",
                    "data: [DONE]"
                ]
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, response)
            }
        )

        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        let stream = try await provider.streamChat(request: .init(
            model: "kimi-k2",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))
        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }

        // The reasoning-only chunk must be preserved — not silently discarded
        #expect(chunks.count == 1)
        #expect(chunks.first?.choices.first?.delta.reasoningContent == "Thinking...")
        #expect(chunks.first?.choices.first?.delta.content == nil)
    }

    @Test("completeChat and listModels forward configured custom headers")
    func forwardsCustomHeaders() async throws {
        let captured = LockedStrings()
        let transport = TestHTTPTransport(
            dataHandler: { request in
                await captured.append(request.value(forHTTPHeaderField: "x-opencode-session") ?? "nil")
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                if request.url?.path.hasSuffix("/models") == true {
                    return try (JSONCoding.encode(OpenAIModels.ModelsResponse(data: [
                        .init(id: "glm-5.3-flash")
                    ])), response)
                }
                return try (JSONCoding.encode(OpenAIModels.ChatCompletionResponse(
                    id: "chatcmpl-1",
                    created: 0,
                    model: "glm-5.3-flash",
                    choices: [.init(
                        index: 0,
                        message: .init(role: "assistant", content: .text("ok")),
                        finishReason: "stop"
                    )]
                )), response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )
        let provider = OpenAIProvider(
            baseURL: "https://opencode.ai/inference/go/v1",
            apiKey: "oc_sk_test",
            name: "OpenCode Go",
            headers: ["x-opencode-session": "llmserverplus"],
            transport: transport
        )

        _ = try await provider.listModels()
        _ = try await provider.completeChat(request: .init(
            model: "glm-5.3-flash",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))

        #expect(await captured.get() == ["llmserverplus", "llmserverplus"])
    }

    @Test("custom headers cannot break bearer authentication")
    func customHeadersKeepAuthentication() async throws {
        let captured = LockedStrings()
        let transport = TestHTTPTransport(
            dataHandler: { request in
                await captured.append(request.value(forHTTPHeaderField: "Authorization") ?? "nil")
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return try (JSONCoding.encode(OpenAIModels.ChatCompletionResponse(
                    id: "chatcmpl-1",
                    created: 0,
                    model: "glm-5.3-flash",
                    choices: [.init(
                        index: 0,
                        message: .init(role: "assistant", content: .text("ok")),
                        finishReason: "stop"
                    )]
                )), response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "secret",
            headers: ["Authorization": "Bearer overridden"],
            transport: transport
        )
        _ = try await provider.completeChat(request: .init(
            model: "glm-5.3-flash",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))
        #expect(await captured.get() == ["Bearer overridden"])
    }

    private func toolTurnRequest() -> OpenAIModels.ChatCompletionRequest {
        OpenAIModels.ChatCompletionRequest(
            model: "subq-savant-1.4-free",
            messages: [
                .init(role: "user", content: .text("What is the weather in Paris?")),
                .init(
                    role: "assistant",
                    toolCalls: [.init(
                        id: "call_1",
                        function: .init(name: "get_weather", arguments: "{\"city\":\"Paris\"}")
                    )]
                ),
                .init(role: "tool", content: .text("{\"temp_c\":12}"), toolCallId: "call_1")
            ],
            tools: [.init(function: .init(name: "get_weather"))]
        )
    }

    @Test("per-model toolResultFields .output moves tool results from content into output")
    func toolResultFieldOutputRewritesToolMessages() async throws {
        let payloadBox = LockedData()
        let transport = TestHTTPTransport(
            dataHandler: { request in
                await payloadBox.set(request.httpBody)
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return try (JSONCoding.encode(OpenAIModels.ChatCompletionResponse(
                    id: "chatcmpl-1",
                    created: 0,
                    model: "subq-savant-1.4-free",
                    choices: [.init(
                        index: 0,
                        message: .init(role: "assistant", content: .text("ok")),
                        finishReason: "stop"
                    )]
                )), response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "secret",
            toolResultFields: ["subq-savant-1.4-free": .output],
            transport: transport
        )

        _ = try await provider.completeChat(request: toolTurnRequest())

        let payload = try #require(await payloadBox.get())
        let json = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        let messages = try #require(json["messages"] as? [[String: Any]])
        let tool = try #require(messages.last)
        #expect(tool["role"] as? String == "tool")
        #expect(tool["output"] as? String == "{\"temp_c\":12}")
        #expect(tool["content"] == nil)
        #expect(tool["tool_call_id"] as? String == "call_1")
        let user = try #require(messages.first)
        #expect(user["content"] as? String == "What is the weather in Paris?")
    }

    @Test("toolResultFields leaves unlisted models on content")
    func toolResultFieldDefaultsToContent() async throws {
        let payloadBox = LockedData()
        let transport = TestHTTPTransport(
            dataHandler: { request in
                await payloadBox.set(request.httpBody)
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return try (JSONCoding.encode(OpenAIModels.ChatCompletionResponse(
                    id: "chatcmpl-1",
                    created: 0,
                    model: "m",
                    choices: [.init(
                        index: 0,
                        message: .init(role: "assistant", content: .text("ok")),
                        finishReason: "stop"
                    )]
                )), response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "secret",
            toolResultFields: ["subq-savant-1.4-free": .output],
            transport: transport
        )

        var request = toolTurnRequest()
        request = OpenAIModels.ChatCompletionRequest(
            model: "qwen3.8-max",
            messages: request.messages,
            tools: request.tools
        )
        _ = try await provider.completeChat(request: request)

        let payload = try #require(await payloadBox.get())
        let json = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        let messages = try #require(json["messages"] as? [[String: Any]])
        let tool = try #require(messages.last)
        #expect(tool["content"] as? String == "{\"temp_c\":12}")
        #expect(tool["output"] == nil)
    }

    @Test("streamChat surfaces the response body on a non-200 status")
    func streamFailureIncludesResponseBody() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: 400,
            httpVersion: nil,
            headerFields: nil
        ))
        let body = Data(
            "{\"error\":{\"message\":\"[validation_error] input/2/output: must be string\"}}".utf8
        )
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    continuation.yield(body)
                    continuation.finish()
                }
                return (stream, response)
            }
        )
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "secret",
            transport: transport
        )

        do {
            _ = try await provider.streamChat(request: .init(
                model: "subq-savant-1.4-free",
                messages: [.init(role: "user", content: .text("hi"))]
            ))
            Issue.record("expected streamChat to throw on HTTP 400")
        } catch let ProviderError.requestFailed(message) {
            #expect(message.contains("HTTP 400"))
            #expect(message.contains("input/2/output"))
        }
    }

    @Test("streamChat surfaces SSE error chunks when choices is nil")
    func streamChatSurfacesSSEErrorChunk() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    continuation.yield(Data(
                        #"data: {"error":{"message":"rate limit exceeded","type":"rate_limit_error"}}"#.utf8
                    ))
                    continuation.finish()
                }
                return (stream, response)
            }
        )
        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        let stream = try await provider.streamChat(request: .init(
            model: "gpt-4o",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        do {
            for try await _ in stream {}
            Issue.record("expected streamChat to throw on SSE error chunk")
        } catch let ProviderError.requestFailed(message) {
            #expect(message.contains("OpenAI stream error"))
            #expect(message.contains("rate limit exceeded"))
        }
    }

    @Test("streamChat surfaces SSE error chunks when StreamChunk decode fails")
    func streamChatSurfacesMalformedShapeSSEErrorChunk() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    continuation.yield(Data(
                        #"data: {"id":123,"error":{"message":"upstream crash"}}"#.utf8
                    ))
                    continuation.finish()
                }
                return (stream, response)
            }
        )
        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        let stream = try await provider.streamChat(request: .init(
            model: "gpt-4o",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        do {
            for try await _ in stream {}
            Issue.record("expected streamChat to throw on malformed-shape SSE error chunk")
        } catch let ProviderError.requestFailed(message) {
            #expect(message.contains("OpenAI stream error"))
            #expect(message.contains("upstream crash"))
        }
    }

    @Test("streamChat yields usage-only chunk with empty choices without error")
    func streamChatYieldsUsageOnlyChunk() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let lines = [
                    #"data: {"id":"chatcmpl-1","created":0,"model":"gpt-4o","choices":[],"usage":{"prompt_tokens":5,"completion_tokens":3,"total_tokens":8}}"#,
                    "data: [DONE]"
                ]
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, response)
            }
        )
        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "secret", transport: transport)
        let stream = try await provider.streamChat(request: .init(
            model: "gpt-4o",
            messages: [.init(role: "user", content: .text("hi"))]
        ))
        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }

        #expect(chunks.count == 1)
        #expect(chunks.first?.choices.isEmpty == true)
        #expect(chunks.first?.usage?.totalTokens == 8)
    }
}
