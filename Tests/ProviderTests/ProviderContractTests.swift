import Foundation
import LLMServerModels
import Providers
import Testing

/// Phase 37 contract fixtures: every accepted `ChatCompletionRequest` control
/// must be forwarded (OpenAI-compatible), mapped (Anthropic/Gemini), or
/// rejected with a structured capability error — never silently dropped.
struct ProviderContractTests {
    /// Table-driven fixture with every accepted control set.
    private static func fullyLoadedRequest(model: String) -> OpenAIModels.ChatCompletionRequest {
        OpenAIModels.ChatCompletionRequest(
            model: model,
            messages: [
                .init(role: "system", content: .text("be brief")),
                .init(role: "user", content: .text("hi"))
            ],
            sessionId: "session-42",
            maxTokens: 256,
            temperature: 0.3,
            topP: 0.9,
            topK: 40,
            minP: 0.05,
            stream: true,
            stop: ["STOP"],
            tools: [.init(function: .init(name: "lookup", description: "finds things", parameters: .object([:])))],
            toolChoice: .specific(.init(function: .init(name: "lookup"))),
            responseFormat: .init(type: "json_object"),
            includeReasoning: true,
            repetitionPenalty: 1.1,
            presencePenalty: 0.2,
            frequencyPenalty: 0.3,
            draftModel: "draft-model",
            numDraftTokens: 4,
            draftStrategy: "mtp",
            drafterPath: "/tmp/draft",
            blockSize: 2,
            branchingBudget: 8,
            logprobs: true,
            topLogprobs: 3,
            thinkingBudget: 128
        )
    }

    // MARK: - OpenAI-compatible lossless forwarding

    @Test("OpenAI provider forwards every accepted control losslessly")
    func openAIForwardsEveryControl() async throws {
        let payloadBox = LockedData()
        let transport = TestHTTPTransport(
            dataHandler: { request in
                await payloadBox.set(request.httpBody)
                let response = try HTTPURLResponse(
                    url: #require(request.url), statusCode: 200, httpVersion: nil, headerFields: nil
                )!
                let body = try JSONCoding.encode(OpenAIModels.ChatCompletionResponse(
                    id: "chatcmpl-1",
                    created: 0,
                    model: "target",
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
        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "k", transport: transport)
        _ = try await provider.completeChat(request: Self.fullyLoadedRequest(model: "target"))

        let payload = try #require(await payloadBox.get())
        let json = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        let expectations: [String: Any] = [
            "session_id": "session-42",
            "max_tokens": 256,
            "temperature": 0.3,
            "top_p": 0.9,
            "top_k": 40,
            "min_p": 0.05,
            "repetition_penalty": 1.1,
            "presence_penalty": 0.2,
            "frequency_penalty": 0.3,
            "draft_model": "draft-model",
            "num_draft_tokens": 4,
            "draft_strategy": "mtp",
            "drafter_path": "/tmp/draft",
            "block_size": 2,
            "branching_budget": 8,
            "logprobs": true,
            "top_logprobs": 3,
            "thinking_budget": 128,
            "include_reasoning": true
        ]
        for (key, expected) in expectations {
            let actual = try #require(json[key], "control \(key) was dropped by the OpenAI-compatible path")
            let actualObject = try #require(actual as? NSObject, "control \(key) is not an NSObject")
            let expectedObject = try #require(expected as? NSObject)
            #expect(actualObject.isEqual(expectedObject), "control \(key) changed value: \(actual) != \(expected)")
        }
        #expect(json["stream"] as? Bool == false, "completeChat must force stream false")
        #expect(json["tools"] != nil)
        #expect(json["tool_choice"] != nil)
        #expect(json["response_format"] != nil)
        #expect(json["stop"] != nil)
    }

    @Test("OpenAI streaming forwards stream true without changing controls")
    func openAIStreamKeepsControls() async throws {
        let payloadBox = LockedData()
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { request in
                await payloadBox.set(request.httpBody)
                let response = try HTTPURLResponse(
                    url: #require(request.url), statusCode: 200, httpVersion: nil, headerFields: nil
                )!
                let lines = [
                    "data: {\"id\":\"c\",\"created\":1,\"model\":\"target\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}",
                    "data: [DONE]"
                ]
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                        continuation.yield(Data("\n".utf8))
                    }
                    continuation.finish()
                }
                return (stream, response)
            }
        )
        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "k", transport: transport)
        let events = try await provider.streamNormalizedEvents(request: Self.fullyLoadedRequest(model: "target"))
        var collected: [NormalizedStreamEvent] = []
        for try await event in events {
            collected.append(event)
        }
        #expect(collected.contains(.content("ok")))

        let payload = try #require(await payloadBox.get())
        let json = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        #expect(json["stream"] as? Bool == true)
        #expect(json["session_id"] as? String == "session-42")
        #expect(json["thinking_budget"] as? Int == 128)
    }

    // MARK: - Structured capability errors instead of silent loss

    private static func requestWithPenalties(model: String) -> OpenAIModels.ChatCompletionRequest {
        OpenAIModels.ChatCompletionRequest(
            model: model,
            messages: [.init(role: "user", content: .text("hi"))],
            presencePenalty: 0.2,
            frequencyPenalty: 0.3
        )
    }

    @Test("Anthropic rejects penalty controls with a structured capability error")
    func anthropicRejectsPenalties() throws {
        #expect(throws: RemoteCapabilityError.self) {
            try AnthropicFormatMapper.openAIRequestToAnthropic(
                Self.requestWithPenalties(model: "claude-x"), stream: false
            )
        }
    }

    @Test("Gemini rejects penalty controls with a structured capability error")
    func geminiRejectsPenalties() throws {
        #expect(throws: RemoteCapabilityError.self) {
            try GeminiFormatMapper.openAIToGeminiRequest(Self.requestWithPenalties(model: "gemini-x"))
        }
    }

    // MARK: - Streaming tool-call fragments, upstream errors, malformed events

    private static func sseTransport(
        lines: [String],
        payloadBox: LockedData? = nil
    ) -> TestHTTPTransport {
        TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { request in
                await payloadBox?.set(request.httpBody)
                let response = try HTTPURLResponse(
                    url: #require(request.url), statusCode: 200, httpVersion: nil, headerFields: nil
                )!
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                        continuation.yield(Data("\n".utf8))
                    }
                    continuation.finish()
                }
                return (stream, response)
            }
        )
    }

    private static let fragmentedToolCallLines = [
        "data: {\"id\":\"c1\",\"created\":1,\"model\":\"m\",\"choices\":[{\"index\":0,\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_1\",\"type\":\"function\",\"function\":{\"name\":\"get_weather\",\"arguments\":\"\"}}]}}]}",
        "data: {\"id\":\"c1\",\"created\":1,\"model\":\"m\",\"choices\":[{\"index\":0,\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"{\\\"city\\\":\"}}]}}]}",
        "data: {\"id\":\"c1\",\"created\":1,\"model\":\"m\",\"choices\":[{\"index\":0,\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"\\\"SF\\\"}\"}}]}}]}",
        "data: {\"id\":\"c1\",\"created\":1,\"model\":\"m\",\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"tool_calls\"}]}",
        "data: [DONE]"
    ]

    @Test("normalized events accumulate fragmented tool-call arguments")
    func normalizedEventsAccumulateToolFragments() async throws {
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "k",
            transport: Self.sseTransport(lines: Self.fragmentedToolCallLines)
        )
        let events = try await provider.streamNormalizedEvents(
            request: .init(model: "m", messages: [.init(role: "user", content: .text("weather?"))], stream: true)
        )
        var collected: [NormalizedStreamEvent] = []
        for try await event in events {
            collected.append(event)
        }
        #expect(collected.contains(.toolInvocation(name: "get_weather", argsJSON: "{\"city\":\"SF\"}")))
        #expect(collected.contains(.finish(reason: "tool_calls")))
    }

    @Test("streamChat preserves tool-call fragment indices and arguments")
    func streamChatPreservesFragments() async throws {
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "k",
            transport: Self.sseTransport(lines: Self.fragmentedToolCallLines)
        )
        let chunks = try await provider.streamChat(
            request: .init(model: "m", messages: [.init(role: "user", content: .text("weather?"))], stream: true)
        )
        var fragments: [(index: Int?, id: String, arguments: String)] = []
        for try await chunk in chunks {
            for toolCall in chunk.choices.first?.delta.toolCalls ?? [] {
                fragments.append((toolCall.index, toolCall.id, toolCall.function.arguments))
            }
        }
        #expect(fragments.count == 3)
        #expect(fragments[0].id == "call_1")
        #expect(fragments[1].arguments == "{\"city\":")
        #expect(fragments[2].arguments == "\"SF\"}")
        #expect(fragments[1].index == 0)
    }

    @Test("upstream error objects surface as thrown provider errors")
    func upstreamErrorObjectsSurface() async throws {
        let lines = [
            "data: {\"error\": {\"message\": \"Rate limit exceeded\", \"type\": \"requests\", \"code\": \"rate_limit_exceeded\"}}"
        ]
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "k",
            transport: Self.sseTransport(lines: lines)
        )
        do {
            let events = try await provider.streamNormalizedEvents(
                request: .init(model: "m", messages: [.init(role: "user", content: .text("hi"))], stream: true)
            )
            for try await _ in events {}
            Issue.record("expected the upstream error object to surface")
        } catch let error as ProviderError {
            #expect("\(error)".contains("rate_limit") || "\(error)".contains("Rate limit"))
        }
    }

    @Test("malformed SSE events are skipped without ending the stream")
    func malformedEventsAreSkipped() async throws {
        let lines = [
            "data: {not valid json",
            "data: {\"id\":\"c1\",\"created\":1,\"model\":\"m\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}",
            "data: [DONE]"
        ]
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "k",
            transport: Self.sseTransport(lines: lines)
        )
        let events = try await provider.streamNormalizedEvents(
            request: .init(model: "m", messages: [.init(role: "user", content: .text("hi"))], stream: true)
        )
        var collected: [NormalizedStreamEvent] = []
        for try await event in events {
            collected.append(event)
        }
        #expect(collected.contains(.content("ok")))
    }

    // MARK: - Tool mapping

    @Test("Anthropic maps tools and tool choice to the Messages wire format")
    func anthropicMapsTools() throws {
        var request = Self.fullyLoadedRequest(model: "claude-x")
        request = OpenAIModels.ChatCompletionRequest(
            model: request.model,
            messages: request.messages,
            maxTokens: request.maxTokens,
            temperature: request.temperature,
            topP: request.topP,
            topK: request.topK,
            stream: request.stream,
            stop: request.stop,
            tools: request.tools,
            toolChoice: request.toolChoice
        )
        let result = try AnthropicFormatMapper.openAIRequestToAnthropic(request, stream: false)
        let tools = try #require(result.tools)
        #expect(tools.first?.name == "lookup")
        #expect(tools.first?.description == "finds things")
        #expect(tools.first?.inputSchema != nil)
        guard case let .specific(choice)? = result.toolChoice else {
            Issue.record("tool_choice was not mapped to a specific Anthropic tool choice")
            return
        }
        #expect(choice.name == "lookup")
    }

    @Test("Gemini maps system messages to systemInstruction, not user turns")
    func geminiMapsSystemInstruction() throws {
        let result = try GeminiFormatMapper.openAIToGeminiRequest(
            Self.fullyLoadedRequest(model: "gemini-x").droppingUnsupportedRemoteControls()
        )
        let instruction = try #require(result.systemInstruction)
        #expect(instruction.parts.compactMap(\.text).joined().contains("be brief"))
        for content in result.contents {
            #expect(content.role != "system")
        }
        #expect(result.contents.first?.role == "user")
        #expect(result.contents.count == 1)
    }

    @Test("Gemini maps tools to function declarations")
    func geminiMapsToolDeclarations() throws {
        let result = try GeminiFormatMapper.openAIToGeminiRequest(
            Self.fullyLoadedRequest(model: "gemini-x").droppingUnsupportedRemoteControls()
        )
        let declarations = try #require(result.tools?.first?.functionDeclarations)
        #expect(declarations.first?.name == "lookup")
        #expect(declarations.first?.description == "finds things")
    }

    // MARK: - Cancellation ownership

    @Test("stopping the consumer cancels the upstream iteration")
    func stoppingConsumerCancelsUpstream() async throws {
        let cancellationFlag = TerminationFlag()
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { request in
                let response = try HTTPURLResponse(
                    url: #require(request.url), statusCode: 200, httpVersion: nil, headerFields: nil
                )!
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    continuation.onTermination = { @Sendable _ in
                        Task { await cancellationFlag.set(true) }
                    }
                    for index in 0 ..< 3 {
                        let line = "data: {\"id\":\"c1\",\"created\":1,\"model\":\"m\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"\(index)\"}}]}"
                        continuation.yield(Data(line.utf8))
                        continuation.yield(Data("\n".utf8))
                    }
                    // Deliberately never finishes; only cancellation can end it.
                }
                return (stream, response)
            }
        )
        let provider = OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "k", transport: transport)
        let events = try await provider.streamNormalizedEvents(
            request: .init(model: "m", messages: [.init(role: "user", content: .text("hi"))], stream: true)
        )

        // Simulate a client disconnect: the consuming task is cancelled while
        // the upstream iterator is still suspended awaiting more data.
        let consumer = Task {
            var received = 0
            for try await _ in events {
                received += 1
            }
            return received
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        consumer.cancel()
        _ = try? await consumer.value

        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if await cancellationFlag.value {
                break
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let cancelled = await cancellationFlag.value
        #expect(cancelled, "upstream iteration must be cancelled when the consumer stops early")
    }
}

actor TerminationFlag {
    private(set) var value = false

    func set(_ newValue: Bool) {
        value = newValue
    }
}

private extension OpenAIModels.ChatCompletionRequest {
    /// Strips controls that no remote provider supports, so mapper tests can
    /// exercise the mapping path rather than the capability-error path.
    func droppingUnsupportedRemoteControls() -> OpenAIModels.ChatCompletionRequest {
        OpenAIModels.ChatCompletionRequest(
            model: model,
            messages: messages,
            sessionId: sessionId,
            maxTokens: maxTokens,
            temperature: temperature,
            topP: topP,
            topK: topK,
            minP: minP,
            stream: stream,
            stop: stop,
            tools: tools,
            toolChoice: toolChoice,
            responseFormat: responseFormat,
            includeReasoning: includeReasoning,
            repetitionPenalty: nil,
            presencePenalty: nil,
            frequencyPenalty: nil,
            draftModel: nil,
            numDraftTokens: nil,
            draftStrategy: nil,
            drafterPath: nil,
            blockSize: nil,
            branchingBudget: nil,
            logprobs: false,
            topLogprobs: nil,
            thinkingBudget: nil
        )
    }
}
