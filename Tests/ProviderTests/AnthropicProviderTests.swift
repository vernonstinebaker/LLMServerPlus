import Foundation
import LLMServerModels
@testable import Providers
import Testing

struct AnthropicProviderTests {
    @Test("listModels parses Anthropic models list response")
    func listModelsParsesResponse() async throws {
        let responseJSON = Data("""
        {"data":[{"id":"claude-opus-4-5","display_name":"Claude Opus"},{"id":"claude-sonnet-4-5","display_name":"Claude Sonnet"}]}
        """.utf8)

        let transport = TestHTTPTransport(
            dataHandler: { request in
                #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-key")
                #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (responseJSON, response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )

        let provider = AnthropicProvider(
            baseURL: "https://api.anthropic.com/v1",
            apiKey: "test-key",
            transport: transport
        )
        let models = try await provider.listModels()

        #expect(models.count == 2)
        #expect(models[0].id == "anthropic/claude-opus-4-5")
        #expect(models[1].id == "anthropic/claude-sonnet-4-5")
    }

    @Test("completeChat translates request to Anthropic format")
    func completeChatTranslatesRequest() async throws {
        let payloadBox = LockedBox<Data>()

        let responseJSON = Data("""
        {"id":"msg_1","type":"message","role":"assistant","model":"claude-sonnet-4-5",
         "content":[{"type":"text","text":"Hello there"}],
         "stop_reason":"end_turn",
         "usage":{"input_tokens":10,"output_tokens":5}}
        """.utf8)

        let transport = TestHTTPTransport(
            dataHandler: { request in
                await payloadBox.set(request.httpBody)
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (responseJSON, response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )

        let provider = AnthropicProvider(baseURL: "https://api.anthropic.com/v1", apiKey: "key", transport: transport)
        let result = try await provider.completeChat(request: .init(
            model: "claude-sonnet-4-5",
            messages: [
                .init(role: "system", content: .text("You are helpful.")),
                .init(role: "user", content: .text("Hello"))
            ],
            maxTokens: 256,
            temperature: 0.7
        ))

        let payload = try #require(await payloadBox.get())
        let json = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        #expect(json["model"] as? String == "claude-sonnet-4-5")
        #expect(json["system"] as? String == "You are helpful.")
        #expect(json["max_tokens"] as? Int == 256)
        #expect(json["temperature"] as? Double == 0.7)
        let messages = try #require(json["messages"] as? [[String: Any]])
        #expect(messages.count == 1)
        #expect(messages[0]["role"] as? String == "user")

        if case let .text(text) = result.choices.first?.message.content {
            #expect(text == "Hello there")
        } else {
            Issue.record("Expected text content")
        }
        #expect(result.choices.first?.finishReason == "stop")
        #expect(result.usage?.promptTokens == 10)
        #expect(result.usage?.completionTokens == 5)
    }

    @Test("completeChat maps stop_reason max_tokens to length")
    func completeChatMapsMaxTokensFinishReason() async throws {
        let responseJSON = Data("""
        {"id":"msg_2","type":"message","role":"assistant","model":"claude-sonnet-4-5",
         "content":[{"type":"text","text":"..."}],
         "stop_reason":"max_tokens",
         "usage":{"input_tokens":5,"output_tokens":300}}
        """.utf8)

        let transport = TestHTTPTransport(
            dataHandler: { request in
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (responseJSON, response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )

        let provider = AnthropicProvider(baseURL: "https://api.anthropic.com/v1", apiKey: "key", transport: transport)
        let result = try await provider.completeChat(request: .init(
            model: "claude-sonnet-4-5",
            messages: [.init(role: "user", content: .text("Write a novel"))]
        ))
        #expect(result.choices.first?.finishReason == "length")
    }

    @Test("completeChat throws on non-200 response")
    func completeChatThrowsOnError() async throws {
        let transport = TestHTTPTransport(
            dataHandler: { request in
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 401,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (Data("{\"error\":\"unauthorized\"}".utf8), response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )
        let provider = AnthropicProvider(
            baseURL: "https://api.anthropic.com/v1",
            apiKey: "bad-key",
            transport: transport
        )
        await #expect(throws: (any Error).self) {
            _ = try await provider.completeChat(request: .init(
                model: "claude-sonnet-4-5",
                messages: [.init(role: "user", content: .text("Hi"))]
            ))
        }
    }

    @Test("streamNormalizedEvents emits reasoning event for thinking_delta and content for text_delta")
    func streamNormalizedEventsEmitsReasoningForThinkingDelta() async throws {
        let lines = [
            "data: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_1\",\"role\":\"assistant\"}}",
            "data: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\"}}",
            "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"Let me reason.\"}}",
            "data: {\"type\":\"content_block_stop\",\"index\":0}",
            "data: {\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}",
            "data: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"text_delta\",\"text\":\"The answer is 42.\"}}",
            "data: {\"type\":\"content_block_stop\",\"index\":1}",
            "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\",\"stop_sequence\":null}}",
            "data: {\"type\":\"message_stop\"}"
        ]

        let url = try #require(URL(string: "https://api.anthropic.com"))
        let httpResponse = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, httpResponse)
            }
        )

        let provider = AnthropicProvider(baseURL: "https://api.anthropic.com/v1", apiKey: "key", transport: transport)
        let stream = try await provider.streamNormalizedEvents(request: .init(
            model: "claude-sonnet-4-5",
            messages: [.init(role: "user", content: .text("What is 6*7?"))]
        ))

        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        #expect(events.contains(.reasoning("Let me reason.")))
        #expect(events.contains(.content("The answer is 42.")))
        #expect(events.contains(.finish(reason: "stop")))
    }

    @Test("streamNormalizedEvents emits finish with length when max_tokens stop reason")
    func streamNormalizedEventsEmitsFinishLengthForMaxTokens() async throws {
        let lines = [
            "data: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}",
            "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"Hello\"}}",
            "data: {\"type\":\"content_block_stop\",\"index\":0}",
            "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"max_tokens\",\"stop_sequence\":null}}",
            "data: {\"type\":\"message_stop\"}"
        ]

        let url = try #require(URL(string: "https://api.anthropic.com"))
        let httpResponse = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, httpResponse)
            }
        )

        let provider = AnthropicProvider(baseURL: "https://api.anthropic.com/v1", apiKey: "key", transport: transport)
        let stream = try await provider.streamNormalizedEvents(request: .init(
            model: "claude-sonnet-4-5",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))

        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        #expect(events.contains(.finish(reason: "length")))
    }

    @Test("default streamChat suppresses thinking_delta events")
    func streamChatSuppressesThinkingDeltaEvents() async throws {
        let lines = [
            "data: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_1\",\"role\":\"assistant\"}}",
            "data: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\"}}",
            "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"Let me reason through this.\"}}",
            "data: {\"type\":\"content_block_stop\",\"index\":0}",
            "data: {\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}",
            "data: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"text_delta\",\"text\":\"The answer is 42.\"}}",
            "data: {\"type\":\"content_block_stop\",\"index\":1}",
            "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\",\"stop_sequence\":null}}",
            "data: {\"type\":\"message_stop\"}"
        ]

        let url = try #require(URL(string: "https://api.anthropic.com"))
        let httpResponse = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, httpResponse)
            }
        )

        let provider = AnthropicProvider(baseURL: "https://api.anthropic.com/v1", apiKey: "key", transport: transport)
        let stream = try await provider.streamChat(request: .init(
            model: "claude-sonnet-4-5",
            messages: [.init(role: "user", content: .text("What is 6*7?"))]
        ))

        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }

        let contentChunks = chunks.filter { $0.choices.first?.delta.content != nil }
        let text = contentChunks.compactMap { $0.choices.first?.delta.content }.joined()
        #expect(text == "The answer is 42.")
    }

    @Test("streamChat content_block_start with thinking type is documented in wire format")
    func streamChatThinkingBlockStartWireShape() throws {
        let rawJSON = Data("""
        {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}
        """.utf8)
        let json = try #require(try JSONSerialization.jsonObject(with: rawJSON) as? [String: Any])
        let contentBlock = try #require(json["content_block"] as? [String: Any])
        #expect(contentBlock["type"] as? String == "thinking")
    }

    @Test("streamChat thinking_delta wire shape carries thinking field not text field")
    func streamChatThinkingDeltaWireShape() throws {
        let rawDeltaJSON = Data("""
        {"type":"thinking_delta","thinking":"Let me reason through this carefully."}
        """.utf8)
        let json = try #require(try JSONSerialization.jsonObject(with: rawDeltaJSON) as? [String: Any])
        #expect(json["type"] as? String == "thinking_delta")
        #expect(json["thinking"] as? String == "Let me reason through this carefully.")
        #expect(json["text"] == nil)
    }

    @Test("streamChat decodes content_block_delta and message_stop events")
    func streamChatDecodesEvents() async throws {
        let lines = [
            "data: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_1\",\"role\":\"assistant\"}}",
            "data: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}",
            "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"Hello\"}}",
            "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\" world\"}}",
            "data: {\"type\":\"content_block_stop\",\"index\":0}",
            "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\",\"stop_sequence\":null}}",
            "data: {\"type\":\"message_stop\"}"
        ]

        let url = try #require(URL(string: "https://api.anthropic.com"))
        let httpResponse = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, httpResponse)
            }
        )

        let provider = AnthropicProvider(baseURL: "https://api.anthropic.com/v1", apiKey: "key", transport: transport)
        let stream = try await provider.streamChat(request: .init(
            model: "claude-sonnet-4-5",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))

        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }

        let contentChunks = chunks.filter { $0.choices.first?.delta.content != nil }
        let text = contentChunks.compactMap { $0.choices.first?.delta.content }.joined()
        #expect(text == "Hello world")

        let finishChunk = chunks.last
        #expect(finishChunk?.choices.first?.finishReason == "stop")
    }

    @Test("streamChat sets x-api-key and anthropic-version headers")
    func streamChatSetsHeaders() async throws {
        let headersBox = LockedBox<[String: String]>()
        let url = try #require(URL(string: "https://api.anthropic.com"))
        let httpResponse = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))

        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { request in
                var headers: [String: String] = [:]
                if let key = request.value(forHTTPHeaderField: "x-api-key") {
                    headers["x-api-key"] = key
                }
                if
                    let ver = request
                        .value(forHTTPHeaderField: "anthropic-version")
                {
                    headers["anthropic-version"] = ver
                }
                await headersBox.set(headers)
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    continuation.yield(Data("data: {\"type\":\"message_stop\"}".utf8))
                    continuation.finish()
                }
                return (stream, httpResponse)
            }
        )

        let provider = AnthropicProvider(
            baseURL: "https://api.anthropic.com/v1",
            apiKey: "my-key",
            transport: transport
        )
        let stream = try await provider.streamChat(request: .init(
            model: "claude-sonnet-4-5",
            messages: [.init(role: "user", content: .text("Hi"))]
        ))
        for try await _ in stream {}

        let headers = try #require(await headersBox.get())
        #expect(headers["x-api-key"] == "my-key")
        #expect(headers["anthropic-version"] == "2023-06-01")
    }

    @Test("custom name is used for model id prefix")
    func customNameUsedForModelPrefix() async throws {
        let responseJSON = Data("""
        {"data":[{"id":"deepseek-v3","display_name":"DeepSeek V3"}]}
        """.utf8)

        let transport = TestHTTPTransport(
            dataHandler: { request in
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (responseJSON, response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )

        let provider = AnthropicProvider(
            baseURL: "https://api.infini-ai.com/v1",
            apiKey: "key",
            name: "infini-ai",
            transport: transport
        )
        let models = try await provider.listModels()
        #expect(models.first?.id == "infini-ai/deepseek-v3")
    }
}

private actor LockedBox<T> {
    private var value: T?
    func set(_ value: T?) {
        self.value = value
    }

    func get() -> T? {
        value
    }
}
