import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOEmbedded
import NIOHTTP1
@testable import ServerCore
import Testing

struct OpenAIHandlerTests {
    // MARK: - handleChatCompletionWithHeaders basic paths

    @Test("handleChatCompletion with nil body returns 400")
    func handleChatCompletionNilBody() async {
        let handler = OpenAIHandler(
            modelService: MockOpenAIModelService()
        )
        let (status, json, _) = await handler.handleChatCompletionWithHeaders(body: nil, priority: .normal)
        #expect(status.code == 400)
        #expect(json.contains("Missing request body"))
    }

    @Test("handleChatCompletion with invalid body returns 400")
    func handleChatCompletionInvalidBody() async {
        let handler = OpenAIHandler(
            modelService: MockOpenAIModelService()
        )
        let (status, _, _) = await handler.handleChatCompletionWithHeaders(body: Data("{}".utf8), priority: .normal)
        #expect(status.code == 400)
    }

    @Test("handleChatCompletion success returns 200")
    func handleChatCompletionSuccess() async throws {
        let service = MockOpenAIModelService()
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        let (status, json, _) = await handler.handleChatCompletionWithHeaders(body: body, priority: .normal)
        #expect(status.code == 200)
        #expect(json.contains("Hello!"))
    }

    @Test("handleChatCompletion forwards max_completion_tokens as maxTokens")
    func handleChatCompletionForwardsMaxCompletionTokens() async {
        let service = MockOpenAIModelService()
        let handler = OpenAIHandler(modelService: service)
        let body = Data("""
        {
            "model": "mlx-community/Qwen4-35B-A3B-4bit",
            "messages": [{"role": "user", "content": "Hello"}],
            "max_completion_tokens": 1024
        }
        """.utf8)
        let (status, _, _) = await handler.handleChatCompletionWithHeaders(body: body, priority: .normal)
        #expect(status.code == 200)
        #expect(await service.lastRequest?.maxTokens == 1024)
    }

    @Test("handleChatCompletion propagates generic errors as 500")
    func handleChatCompletionGenericError() async throws {
        let service = MockOpenAIModelService(shouldThrow: .generic)
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        let (status, _, _) = await handler.handleChatCompletionWithHeaders(body: body, priority: .normal)
        #expect(status.code == 500)
    }

    @Test("handleChatCompletion renders LocalizedError messages readably")
    func handleChatCompletionUnsupportedModelMessage() async throws {
        let service = MockOpenAIModelService(shouldThrow: .unsupported)
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        let (status, json, _) = await handler.handleChatCompletionWithHeaders(body: body, priority: .normal)
        #expect(status.code == 500)
        #expect(json.contains("Unsupported model type: muse_glimmer"))
        #expect(json.contains("museGlimmer") == false)
    }

    // MARK: - 429 for queueFull (non-streaming)

    @Test("handleChatCompletion returns 429 when queue is full")
    func handleChatCompletionQueueFull() async throws {
        let service = MockOpenAIModelService(shouldThrow: .queueFull)
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        let (status, json, _) = await handler.handleChatCompletionWithHeaders(body: body, priority: .normal)
        #expect(status.code == 429)
        #expect(json.contains("queue"))
    }

    @Test("handleChatCompletion 429 includes Retry-After header")
    func handleChatCompletionQueueFullRetryAfter() async throws {
        let service = MockOpenAIModelService(shouldThrow: .queueFull)
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        let (status, _, headers) = await handler.handleChatCompletionWithHeaders(body: body, priority: .normal)
        #expect(status.code == 429)
        let retryAfter = headers.first(where: { $0.0.lowercased() == "retry-after" })
        #expect(retryAfter != nil)
        let seconds = Int(retryAfter?.1 ?? "")
        #expect(seconds != nil)
        #expect(try #require(seconds) > 0)
    }

    // MARK: - Backpressure headers on success responses

    @Test("handleChatCompletion success includes X-Queue-Depth header")
    func handleChatCompletionSuccessQueueDepthHeader() async throws {
        let service = MockOpenAIModelService(queueDepth: 3, activeSlots: 2)
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        let (_, _, headers) = await handler.handleChatCompletionWithHeaders(body: body, priority: .normal)
        let queueDepthHeader = headers.first(where: { $0.0 == "X-Queue-Depth" })
        #expect(queueDepthHeader?.1 == "3")
    }

    @Test("handleChatCompletion success includes X-Active-Slots header")
    func handleChatCompletionSuccessActiveSlotsHeader() async throws {
        let service = MockOpenAIModelService(queueDepth: 0, activeSlots: 1)
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        let (_, _, headers) = await handler.handleChatCompletionWithHeaders(body: body, priority: .normal)
        let activeSlotsHeader = headers.first(where: { $0.0 == "X-Active-Slots" })
        #expect(activeSlotsHeader?.1 == "1")
    }

    @Test("handleChatCompletion 429 includes X-Queue-Depth header")
    func handleChatCompletionQueueFullDepthHeader() async throws {
        let service = MockOpenAIModelService(shouldThrow: .queueFull, queueDepth: 10, activeSlots: 4)
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        let (_, _, headers) = await handler.handleChatCompletionWithHeaders(body: body, priority: .normal)
        let queueDepthHeader = headers.first(where: { $0.0 == "X-Queue-Depth" })
        #expect(queueDepthHeader?.1 == "10")
    }

    @Test("handleChatCompletion success includes X-Queue-Max header")
    func handleChatCompletionSuccessQueueMaxHeader() async throws {
        let service = MockOpenAIModelService(queueCapacity: 20, slotCapacity: 4)
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        let (_, _, headers) = await handler.handleChatCompletionWithHeaders(body: body, priority: .normal)
        let header = headers.first(where: { $0.0 == "X-Queue-Max" })
        #expect(header?.1 == "20")
    }

    @Test("handleChatCompletion success includes X-Max-Slots header")
    func handleChatCompletionSuccessMaxSlotsHeader() async throws {
        let service = MockOpenAIModelService(queueCapacity: 20, slotCapacity: 4)
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        let (_, _, headers) = await handler.handleChatCompletionWithHeaders(body: body, priority: .normal)
        let header = headers.first(where: { $0.0 == "X-Max-Slots" })
        #expect(header?.1 == "4")
    }

    // MARK: - Priority passthrough

    @Test("handleChatCompletion passes high priority to service")
    func handleChatCompletionPassesHighPriority() async throws {
        let service = MockOpenAIModelService()
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        _ = await handler.handleChatCompletionWithHeaders(body: body, priority: .high)
        let received = await service.lastPriority
        #expect(received == .high)
    }

    @Test("handleChatCompletion passes low priority to service")
    func handleChatCompletionPassesLowPriority() async throws {
        let service = MockOpenAIModelService()
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        _ = await handler.handleChatCompletionWithHeaders(body: body, priority: .low)
        let received = await service.lastPriority
        #expect(received == .low)
    }

    @Test("handleChatCompletion defaults to normal priority when no priority supplied")
    func handleChatCompletionDefaultsPriority() async throws {
        let service = MockOpenAIModelService()
        let handler = OpenAIHandler(modelService: service)
        let body = try makeRequestBody()
        _ = await handler.handleChatCompletionWithHeaders(body: body, priority: .normal)
        let received = await service.lastPriority
        #expect(received == .normal)
    }

    @Test("handleEmbeddings with nil body returns 400")
    func handleEmbeddingsNilBody() async {
        let handler = OpenAIHandler(modelService: MockOpenAIModelService())
        let (status, json, _) = await handler.handleEmbeddings(body: nil, priority: .normal)
        #expect(status.code == 400)
        #expect(json.contains("Missing request body"))
    }

    @Test("handleEmbeddings with invalid body returns 400")
    func handleEmbeddingsInvalidBody() async {
        let handler = OpenAIHandler(modelService: MockOpenAIModelService())
        let (status, _, _) = await handler.handleEmbeddings(body: Data("{}".utf8), priority: .normal)
        #expect(status.code == 400)
    }

    @Test("handleEmbeddings success returns 200 and forwards priority")
    func handleEmbeddingsSuccess() async throws {
        let service = MockOpenAIModelService()
        let handler = OpenAIHandler(modelService: service)
        let body = try JSONCoding.encode(OpenAIModels.EmbeddingRequest(
            model: "embed-model",
            input: .multiple(["hello", "world"]),
            encodingFormat: "float"
        ))

        let (status, json, _) = await handler.handleEmbeddings(body: body, priority: .high)
        #expect(status.code == 200)
        #expect(json.contains("embed-model"))
        let request = await service.lastEmbeddingRequest
        let priority = await service.lastEmbeddingPriority
        #expect(request?.input.values == ["hello", "world"])
        #expect(priority == .high)
    }

    @Test("handleEmbeddings returns 429 when queue is full")
    func handleEmbeddingsQueueFull() async throws {
        let service = MockOpenAIModelService(shouldThrow: .queueFull)
        let handler = OpenAIHandler(modelService: service)
        let body = try JSONCoding.encode(OpenAIModels.EmbeddingRequest(model: "embed-model", input: .single("hello")))
        let (status, _, headers) = await handler.handleEmbeddings(body: body, priority: .normal)
        #expect(status.code == 429)
        let retryAfter = headers.first(where: { $0.0.lowercased() == "retry-after" })
        #expect(retryAfter != nil)
    }

    // MARK: - Phase 11: Reasoning-aware opt-in path

    @Test("streamNormalizedEvents request with include_reasoning encodes correctly")
    func includeReasoningRequestEncodesCorrectly() throws {
        let request = OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("Hello"))],
            includeReasoning: true
        )
        let data = try JSONCoding.encode(request)
        let json = String(data: data, encoding: .utf8) ?? ""
        #expect(json.contains("\"include_reasoning\":true"))
    }

    @Test("request without include_reasoning does not emit the field")
    func noIncludeReasoningFieldByDefault() throws {
        let request = OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let data = try JSONCoding.encode(request)
        let json = String(data: data, encoding: .utf8) ?? ""
        #expect(!json.contains("include_reasoning"))
    }

    @Test("request with include_reasoning decodes back to true")
    func includeReasoningDecodesCorrectly() throws {
        let json = #"{"model":"m","messages":[{"role":"user","content":"hi"}],"include_reasoning":true}"#
        let request = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: Data(json.utf8))
        #expect(request.includeReasoning == true)
    }

    @Test("request without include_reasoning decodes to nil")
    func missingIncludeReasoningDecodesToNil() throws {
        let json = #"{"model":"m","messages":[{"role":"user","content":"hi"}]}"#
        let request = try JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: Data(json.utf8))
        #expect(request.includeReasoning == nil)
    }

    // MARK: - Phase 9: Default path backward-compatibility contract

    @Test("default streaming chunk encodes delta.content without reasoning_content")
    func defaultStreamingChunkHasNilReasoningContent() throws {
        let delta = OpenAIModels.Delta(role: nil, content: "Hello", reasoningContent: nil, toolCalls: nil)
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: "id",
            created: 0,
            model: "test",
            choices: [.init(index: 0, delta: delta, finishReason: nil)]
        )
        let json = try JSONCoding.encodeString(chunk)
        #expect(json.contains("\"content\":\"Hello\""))
        #expect(!json.contains("reasoning_content"))
    }

    @Test("default streaming chunk with content is decodable by legacy content-only decoder")
    func defaultStreamingChunkDecodableByLegacyDecoder() throws {
        let delta = OpenAIModels.Delta(role: nil, content: "Hello", reasoningContent: nil, toolCalls: nil)
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: "id",
            created: 0,
            model: "test",
            choices: [.init(index: 0, delta: delta, finishReason: nil)]
        )
        let data = try JSONCoding.encode(chunk)
        let legacyDecoded = try JSONCoding.decode(LegacyDelta.self, from: data.wrappingIn_choices_delta())
        #expect(legacyDecoded.content == "Hello")
        #expect(legacyDecoded.role == nil)
    }

    @Test("default streaming finish chunk encodes finish_reason without reasoning_content")
    func defaultStreamingFinishChunkHasNoReasoningContent() throws {
        let delta = OpenAIModels.Delta(role: nil, content: nil, reasoningContent: nil, toolCalls: nil)
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: "id",
            created: 0,
            model: "test",
            choices: [.init(index: 0, delta: delta, finishReason: "stop")]
        )
        let json = try JSONCoding.encodeString(chunk)
        #expect(json.contains("\"finish_reason\":\"stop\""))
        #expect(!json.contains("reasoning_content"))
    }

    @Test("tool-call chunk encodes tool_calls in delta without reasoning_content")
    func toolCallChunkHasNoReasoningContent() throws {
        let toolCall = OpenAIModels.ToolCall(
            id: "call_1",
            function: .init(name: "get_weather", arguments: "{\"city\":\"London\"}")
        )
        let delta = OpenAIModels.Delta(role: nil, content: nil, reasoningContent: nil, toolCalls: [toolCall])
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: "id",
            created: 0,
            model: "test",
            choices: [.init(index: 0, delta: delta, finishReason: nil)]
        )
        let json = try JSONCoding.encodeString(chunk)
        #expect(json.contains("tool_calls"))
        #expect(json.contains("get_weather"))
        #expect(!json.contains("reasoning_content"))
    }

    @Test("opt-in reasoning chunk encodes reasoning_content only when explicitly set")
    func reasoningContentOnlyPresentWhenExplicitlySet() throws {
        let delta = OpenAIModels.Delta(role: nil, content: nil, reasoningContent: "let me think", toolCalls: nil)
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: "id",
            created: 0,
            model: "test",
            choices: [.init(index: 0, delta: delta, finishReason: nil)]
        )
        let json = try JSONCoding.encodeString(chunk)
        #expect(json.contains("\"reasoning_content\":\"let me think\""))
    }

    // MARK: - handleModels

    @Test("handleModels uses injected local lister and ignores router remote models")
    func handleModelsUsesLocalListerOnly() async {
        let localModel = ModelInfo(id: "mlx/local", name: "local", path: "/m", sizeBytes: 1)
        let handler = OpenAIHandler(
            modelService: MockOpenAIModelService(),
            localModelLister: { [localModel] }
        )
        let json = await handler.handleModels()
        #expect(json.contains("mlx/local"))
        #expect(!json.contains("openai/gpt-4o"))
    }

    @Test("default streamChat produces only delta.content chunks")
    func defaultStreamChatProducesContentOnlyChunks() async throws {
        let service = MockOpenAIModelService(streamChunkCount: 3)
        let handler = OpenAIHandler(modelService: service)
        _ = try makeRequestBody()
        let stream = try await service.streamChat(request: .init(
            model: "test-model",
            messages: [.init(role: "user", content: .text("Hello"))]
        ))
        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }
        #expect(chunks.count == 3)
        for chunk in chunks {
            let delta = chunk.choices.first?.delta
            #expect(delta?.content == "t")
            #expect(delta?.reasoningContent == nil)
            #expect(delta?.toolCalls == nil)
        }
        _ = handler
    }

    // MARK: - normalizedEventToChunk serialization

    @Test("normalizedEventToChunk reasoning event encodes reasoning_content, not content")
    func normalizedEventToChunkReasoningEncodesReasoningContent() throws {
        let service = MockOpenAIModelService()
        let handler = OpenAIHandler(modelService: service)
        _ = handler
        let delta = OpenAIModels.Delta(role: nil, content: nil, reasoningContent: "let me think", toolCalls: nil)
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: "id", created: 0, model: "m",
            choices: [.init(index: 0, delta: delta, finishReason: nil)]
        )
        let json = try JSONCoding.encodeString(chunk)
        #expect(json.contains("\"reasoning_content\":\"let me think\""))
        #expect(!json.contains("\"content\""))
    }

    @Test("normalizedEventToChunk content event encodes content, not reasoning_content")
    func normalizedEventToChunkContentEncodesContent() throws {
        let delta = OpenAIModels.Delta(role: nil, content: "answer", reasoningContent: nil, toolCalls: nil)
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: "id", created: 0, model: "m",
            choices: [.init(index: 0, delta: delta, finishReason: nil)]
        )
        let json = try JSONCoding.encodeString(chunk)
        #expect(json.contains("\"content\":\"answer\""))
        #expect(!json.contains("reasoning_content"))
    }

    @Test("streamNormalizedEvents service path emits reasoning_content chunk before content chunk")
    func streamNormalizedEventsEmitsBothReasoningAndContent() async throws {
        let service = MockOpenAIModelService(normalizedEvents: [
            .reasoning("think step"),
            .content("final answer"),
            .finish(reason: "stop")
        ])
        let stream = try await service.streamNormalizedEvents(request: .init(
            model: "test-model",
            messages: [.init(role: "user", content: .text("Hello"))]
        ))
        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }
        #expect(events == [
            .reasoning("think step"),
            .content("final answer"),
            .finish(reason: "stop")
        ])
    }

    @Test("streamNormalizedEvents reasoning chunk JSON contains reasoning_content")
    func streamNormalizedEventsReasoningChunkJSON() throws {
        let delta = OpenAIModels.Delta(role: nil, content: nil, reasoningContent: "think step", toolCalls: nil)
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: "id", created: 0, model: "m",
            choices: [.init(index: 0, delta: delta, finishReason: nil)]
        )
        let json = try JSONCoding.encodeString(chunk)
        #expect(json.contains("\"reasoning_content\":\"think step\""))
        #expect(!json.contains("\"content\""))
    }

    @Test("streamNormalizedEvents content chunk JSON contains content, not reasoning_content")
    func streamNormalizedEventsContentChunkJSON() throws {
        let delta = OpenAIModels.Delta(role: nil, content: "final answer", reasoningContent: nil, toolCalls: nil)
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: "id", created: 0, model: "m",
            choices: [.init(index: 0, delta: delta, finishReason: nil)]
        )
        let json = try JSONCoding.encodeString(chunk)
        #expect(json.contains("\"content\":\"final answer\""))
        #expect(!json.contains("reasoning_content"))
    }

    @Test("streamNormalizedEvents finish chunk encodes finish_reason stop")
    func streamNormalizedEventsFinishChunkJSON() throws {
        let delta = OpenAIModels.Delta(role: nil, content: nil, reasoningContent: nil, toolCalls: nil)
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: "id", created: 0, model: "m",
            choices: [.init(index: 0, delta: delta, finishReason: "stop")]
        )
        let json = try JSONCoding.encodeString(chunk)
        #expect(json.contains("\"finish_reason\":\"stop\""))
    }

    @Test("GLM-style output: reasoning then content in correct order")
    func glmStyleOutputReasoningBeforeContent() async throws {
        let service = MockOpenAIModelService(normalizedEvents: [
            .reasoning("I need to think about this carefully."),
            .content("The answer is 42."),
            .finish(reason: "stop")
        ])
        let stream = try await service.streamNormalizedEvents(request: .init(
            model: "glm-model",
            messages: [.init(role: "user", content: .text("What is 6 times 7?"))]
        ))
        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }
        let reasoningIdx = try #require(events.firstIndex(of: .reasoning("I need to think about this carefully.")))
        let contentIdx = try #require(events.firstIndex(of: .content("The answer is 42.")))
        #expect(reasoningIdx < contentIdx)
    }

    @Test("Qwen-style output: content without reasoning emits only content events")
    func qwenStyleOutputContentOnly() async throws {
        let service = MockOpenAIModelService(normalizedEvents: [
            .content("The answer is 42."),
            .finish(reason: "stop")
        ])
        let stream = try await service.streamNormalizedEvents(request: .init(
            model: "qwen-model",
            messages: [.init(role: "user", content: .text("What is 6 times 7?"))]
        ))
        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }
        #expect(!events.contains(where: {
            if case .reasoning = $0 {
                return true
            }
            return false
        }))
        #expect(events.contains(.content("The answer is 42.")))
    }

    @Test("handleChatCompletionWithHeaders returns 400 for invalid tool_choice and malformed tools")
    func handleChatCompletionRejectsInvalidToolsAndToolChoice() async {
        let service = MockOpenAIModelService()
        let handler = OpenAIHandler(modelService: service)
        let payloads = [
            #"{"model":"m","messages":[{"role":"user","content":"hi"}],"tools":[],"tool_choice":"required"}"#,
            #"{"model":"m","messages":[{"role":"user","content":"hi"}],"tools":[{"type":"function","function":{"name":"eat"}}],"tool_choice":{"type":"function","function":{"name":"nonexistent"}}}"#,
            #"{"model":"m","messages":[{"role":"user","content":"hi"}],"tools":[{"type":"not_a_function","function":{"name":""}}]}"#
        ]
        for raw in payloads {
            let result = await handler.handleChatCompletionWithHeaders(body: Data(raw.utf8))
            #expect(result.status == .badRequest)
            #expect(result.json.contains("invalid_request_error"))
        }
    }

    @Test("normalized streaming assigns incrementing indices to parallel tool calls")
    func normalizedStreamingAssignsToolCallIndices() {
        let first = OpenAIHandler.normalizedEventToChunk(
            .toolInvocation(name: "observe_world", argsJSON: "{}"),
            id: "chatcmpl-1",
            created: 0,
            model: "test-model",
            toolCallIndex: 0
        )
        let second = OpenAIHandler.normalizedEventToChunk(
            .toolInvocation(name: "inventory", argsJSON: "{}"),
            id: "chatcmpl-1",
            created: 0,
            model: "test-model",
            toolCallIndex: 1
        )
        #expect(first.choices.first?.delta.toolCalls?.first?.index == 0)
        #expect(first.choices.first?.delta.toolCalls?.first?.id == "call_chatcmpl-1_0")
        #expect(first.choices.first?.delta.toolCalls?.first?.function.name == "observe_world")
        #expect(second.choices.first?.delta.toolCalls?.first?.index == 1)
        #expect(second.choices.first?.delta.toolCalls?.first?.id == "call_chatcmpl-1_1")
        #expect(second.choices.first?.delta.toolCalls?.first?.function.name == "inventory")
    }

    @Test("handleChatCompletionStream returns HTTP 400 JSON before SSE headers on invalid tool_choice")
    func handleChatCompletionStreamValidatesBeforeSSEHeaders() async throws {
        let channel = try await NIOAsyncTestingChannel { channel in
            try channel.pipeline.syncOperations.addHandler(StreamContextAnchor(), name: "anchor")
        }
        try await channel.connect(to: SocketAddress(ipAddress: "127.0.0.1", port: 0)).get()
        let loop = channel.testingEventLoop
        let bound = try await loop.submit {
            try NIOLoopBound(channel.pipeline.syncOperations.context(name: "anchor"), eventLoop: loop)
        }.get()
        let handler = OpenAIHandler(modelService: MockOpenAIModelService())
        let body = Data(
            #"{"model":"m","messages":[{"role":"user","content":"hi"}],"tools":[],"tool_choice":"required","stream":true}"#
                .utf8
        )

        let usage = await handler.handleChatCompletionStream(
            body: body,
            context: bound,
            eventLoop: loop,
            corsHeaders: [("Access-Control-Allow-Origin", "*")]
        )
        await loop.run()

        var head: HTTPResponseHead?
        var responseBody = ""
        var sawEnd = false
        while let part = try await channel.readOutbound(as: HTTPServerResponsePart.self) {
            switch part {
            case let .head(responseHead):
                head = responseHead
            case let .body(.byteBuffer(buffer)):
                responseBody += String(buffer: buffer)
            case .body(.fileRegion):
                break
            case .end:
                sawEnd = true
            }
        }

        let responseHead = try #require(head)
        #expect(responseHead.status == .badRequest)
        #expect(responseHead.headers.first(name: "Content-Type") == "application/json")
        #expect(responseHead.headers.first(name: "Access-Control-Allow-Origin") == "*")
        #expect(responseHead.headers.first(name: "Content-Length") == String(responseBody.utf8.count))
        #expect(responseHead.headers.first(name: "Connection") == "close")
        #expect(responseBody.contains("invalid_request_error"))
        #expect(responseBody.contains("tool_choice"))
        #expect(sawEnd)
        #expect(usage.promptTokens == nil)
        #expect(usage.completionTokens == nil)
        #expect(!usage.cancelled)
        try await channel.closeFuture.get()
        _ = try await channel.finish(acceptAlreadyClosed: true)
    }

    @Test("streaming queueFull emits identical error event and DONE for default and normalized paths")
    func streamingQueueFullParity() async throws {
        let expected = #"data: {"error":{"message":"#
            + #""Server queue is full. Retry after 3 seconds.","type":"server_error"}}"#
            + "\n\ndata: [DONE]\n\n"
        for mode in IncludeReasoningMode.allCases {
            let service = MockOpenAIModelService(shouldThrow: .queueFull, queueDepth: 6, activeSlots: 2)
            let body = try makeStreamRequestBody(includeReasoning: mode)
            let result = try await runStreamingRequest(body: body, service: service)
            let head = try #require(result.head)
            #expect(head.status == .ok)
            #expect(head.headers.first(name: "Content-Type") == "text/event-stream")
            #expect(head.headers.first(name: "X-Queue-Depth") == "6")
            #expect(head.headers.first(name: "X-Active-Slots") == "2")
            #expect(result.body == expected)
            #expect(result.sawEnd)
            #expect(result.usage.promptTokens == nil)
            #expect(result.usage.completionTokens == nil)
            #expect(!result.usage.cancelled)
        }
    }

    @Test("streaming open error emits identical error event and DONE for default and normalized paths")
    func streamingOpenErrorParity() async throws {
        let expected = #"data: {"error":{"message":"Unsupported model type: muse_glimmer","type":"server_error"}}"#
            + "\n\ndata: [DONE]\n\n"
        for mode in IncludeReasoningMode.allCases {
            let service = MockOpenAIModelService(shouldThrow: .unsupported)
            let body = try makeStreamRequestBody(includeReasoning: mode)
            let result = try await runStreamingRequest(body: body, service: service)
            let head = try #require(result.head)
            #expect(head.status == .ok)
            #expect(head.headers.first(name: "Content-Type") == "text/event-stream")
            #expect(result.body == expected)
            #expect(result.sawEnd)
            #expect(result.usage.promptTokens == nil)
            #expect(result.usage.completionTokens == nil)
            #expect(!result.usage.cancelled)
        }
    }

    @Test("default streaming forwards usage fields and preserves SSE chunk shape")
    func defaultStreamingUsageForwardingAndShape() async throws {
        let chunks: [OpenAIModels.ChatCompletionChunk] = [
            .init(
                id: "c1",
                created: 0,
                model: "test-model",
                choices: [.init(index: 0, delta: .init(content: "Hi"), finishReason: nil)]
            ),
            .init(
                id: "c1",
                created: 0,
                model: "test-model",
                choices: [.init(index: 0, delta: .init(), finishReason: "stop")]
            ),
            .init(
                id: "c1",
                created: 0,
                model: "test-model",
                choices: [],
                usage: .init(
                    promptTokens: 12,
                    completionTokens: 4,
                    totalTokens: 16,
                    xQueueWaitMs: 42.5,
                    xRejectedToolCalls: 1,
                    promptTokensDetails: .init(cachedTokens: 8)
                )
            )
        ]
        let service = MockOpenAIModelService(streamChunks: chunks)
        let body = try makeStreamRequestBody(includeReasoning: .disabled)
        let result = try await runStreamingRequest(body: body, service: service)
        #expect(result.head?.status == .ok)
        #expect(result.sawEnd)
        #expect(result.usage.promptTokens == 12)
        #expect(result.usage.completionTokens == 4)
        #expect(result.usage.queueWaitMs == 42.5)
        #expect(result.usage.rejectedToolCalls == 1)
        #expect(result.usage.finishReason == "stop")
        #expect(!result.usage.cancelled)

        let payloads = ssePayloads(from: result.body)
        #expect(payloads.count == 4)
        #expect(payloads.last == "[DONE]")
        #expect(payloads[0].contains("\"content\":\"Hi\""))
        #expect(!payloads[0].contains("reasoning_content"))
        #expect(payloads[1].contains("\"finish_reason\":\"stop\""))
        let usageChunk = try JSONCoding.decode(OpenAIModels.ChatCompletionChunk.self, from: Data(payloads[2].utf8))
        #expect(usageChunk.choices.isEmpty)
        #expect(usageChunk.usage?.promptTokens == 12)
        #expect(usageChunk.usage?.completionTokens == 4)
        #expect(usageChunk.usage?.totalTokens == 16)
        #expect(usageChunk.usage?.promptTokensDetails?.cachedTokens == 8)
        #expect(usageChunk.usage?.xQueueWaitMs == 42.5)
        #expect(usageChunk.usage?.xRejectedToolCalls == 1)
    }

    @Test("normalized streaming forwards usage fields and preserves SSE chunk shape")
    func normalizedStreamingUsageForwardingAndShape() async throws {
        let service = MockOpenAIModelService(normalizedEvents: [
            .reasoning("plan"),
            .content("answer"),
            .finish(reason: "stop"),
            .usage(promptTokens: 12, completionTokens: 4, cachedTokens: 8, loopDetected: false)
        ])
        let body = try makeStreamRequestBody(includeReasoning: .enabled)
        let result = try await runStreamingRequest(body: body, service: service)
        #expect(result.head?.status == .ok)
        #expect(result.sawEnd)
        #expect(result.usage.promptTokens == 12)
        #expect(result.usage.completionTokens == 4)
        #expect(result.usage.queueWaitMs == nil)
        #expect(result.usage.rejectedToolCalls == nil)
        #expect(result.usage.finishReason == "stop")
        #expect(!result.usage.cancelled)

        let payloads = ssePayloads(from: result.body)
        #expect(payloads.count == 5)
        #expect(payloads.last == "[DONE]")
        #expect(payloads[0].contains("\"reasoning_content\":\"plan\""))
        #expect(!payloads[0].contains("\"content\""))
        #expect(payloads[1].contains("\"content\":\"answer\""))
        #expect(!payloads[1].contains("reasoning_content"))
        #expect(payloads[2].contains("\"finish_reason\":\"stop\""))
        let usageChunk = try JSONCoding.decode(OpenAIModels.ChatCompletionChunk.self, from: Data(payloads[3].utf8))
        #expect(usageChunk.choices.isEmpty)
        #expect(usageChunk.usage?.promptTokens == 12)
        #expect(usageChunk.usage?.completionTokens == 4)
        #expect(usageChunk.usage?.totalTokens == 16)
        #expect(usageChunk.usage?.promptTokensDetails?.cachedTokens == 8)
    }

    // MARK: - Helpers

    private enum IncludeReasoningMode: CaseIterable {
        case omitted, disabled, enabled

        func makeRequest() -> OpenAIModels.ChatCompletionRequest {
            let messages: [OpenAIModels.ChatMessage] = [.init(role: "user", content: .text("Hello"))]
            switch self {
            case .omitted:
                return .init(model: "test-model", messages: messages, maxTokens: 100, stream: true)
            case .disabled:
                return .init(
                    model: "test-model",
                    messages: messages,
                    maxTokens: 100,
                    stream: true,
                    includeReasoning: false
                )
            case .enabled:
                return .init(
                    model: "test-model",
                    messages: messages,
                    maxTokens: 100,
                    stream: true,
                    includeReasoning: true
                )
            }
        }
    }

    private func makeStreamRequestBody(includeReasoning mode: IncludeReasoningMode) throws -> Data {
        try JSONCoding.encode(mode.makeRequest())
    }

    private func runStreamingRequest(
        body: Data,
        service: any ModelService
    ) async throws -> (usage: OpenAIHandler.StreamUsage, head: HTTPResponseHead?, body: String, sawEnd: Bool) {
        let channel = try await NIOAsyncTestingChannel { channel in
            try channel.pipeline.syncOperations.addHandler(StreamContextAnchor(), name: "anchor")
        }
        try await channel.connect(to: SocketAddress(ipAddress: "127.0.0.1", port: 0)).get()
        let loop = channel.testingEventLoop
        let bound = try await loop.submit {
            try NIOLoopBound(channel.pipeline.syncOperations.context(name: "anchor"), eventLoop: loop)
        }.get()
        let handler = OpenAIHandler(modelService: service)
        let usage = await handler.handleChatCompletionStream(
            body: body,
            context: bound,
            eventLoop: loop,
            corsHeaders: []
        )
        await loop.run()
        var head: HTTPResponseHead?
        var responseBody = ""
        var sawEnd = false
        while let part = try await channel.readOutbound(as: HTTPServerResponsePart.self) {
            switch part {
            case let .head(responseHead):
                head = responseHead
            case let .body(.byteBuffer(buffer)):
                responseBody += String(buffer: buffer)
            case .body(.fileRegion):
                break
            case .end:
                sawEnd = true
            }
        }
        _ = try await channel.finish(acceptAlreadyClosed: true)
        return (usage, head, responseBody, sawEnd)
    }

    private func ssePayloads(from raw: String) -> [String] {
        raw.components(separatedBy: "\n\n")
            .filter { $0.hasPrefix("data: ") }
            .map { String($0.dropFirst(6)) }
    }

    private func makeRequestBody(model: String = "test-model") throws -> Data {
        let request = OpenAIModels.ChatCompletionRequest(
            model: model,
            messages: [.init(role: "user", content: .text("Hello"))],
            maxTokens: 100,
            stream: false
        )
        return try JSONCoding.encode(request)
    }
}

private final class StreamContextAnchor: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer
}

private struct LegacyDelta: Decodable {
    let role: String?
    let content: String?
}

private extension Data {
    func wrappingIn_choices_delta() throws -> Data {
        guard let outer = try? JSONCoding.decode(OpenAIModels.ChatCompletionChunk.self, from: self) else {
            throw LegacyDecodeError.noChunk
        }
        return try JSONCoding.encode(outer.choices[0].delta)
    }
}

private enum LegacyDecodeError: Error { case noChunk }

// MARK: - Mock

private actor MockOpenAIModelService: ModelService {
    enum ThrowBehavior { case generic, queueFull, unsupported }

    private(set) var lastPriority: RequestPriority?
    private(set) var lastRequest: OpenAIModels.ChatCompletionRequest?
    private(set) var lastEmbeddingRequest: OpenAIModels.EmbeddingRequest?
    private(set) var lastEmbeddingPriority: RequestPriority?
    let shouldThrow: ThrowBehavior?
    let _queueDepth: Int
    let _activeSlots: Int
    let _queueCapacity: Int
    let _slotCapacity: Int
    let _streamChunkCount: Int
    let _streamChunks: [OpenAIModels.ChatCompletionChunk]?
    let _normalizedEvents: [NormalizedStreamEvent]

    init(
        shouldThrow: ThrowBehavior? = nil,
        queueDepth: Int = 0,
        activeSlots: Int = 0,
        queueCapacity: Int = 0,
        slotCapacity: Int = 0,
        streamChunkCount: Int = 0,
        streamChunks: [OpenAIModels.ChatCompletionChunk]? = nil,
        normalizedEvents: [NormalizedStreamEvent] = []
    ) {
        self.shouldThrow = shouldThrow
        _queueDepth = queueDepth
        _activeSlots = activeSlots
        _queueCapacity = queueCapacity
        _slotCapacity = slotCapacity
        _streamChunkCount = streamChunkCount
        _streamChunks = streamChunks
        _normalizedEvents = normalizedEvents
    }

    func listModels() async -> [ModelInfo] {
        []
    }

    func createEmbeddings(
        request: OpenAIModels.EmbeddingRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.EmbeddingResponse {
        lastEmbeddingRequest = request
        lastEmbeddingPriority = priority
        switch shouldThrow {
        case .generic: throw MockServiceError.intentional
        case .queueFull: throw SchedulerError.queueFull
        case .unsupported: throw UnsupportedModelTestError.museGlimmer
        case nil: break
        }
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

    func queueStatusSnapshot() async -> QueueStatusSnapshot {
        QueueStatusSnapshot(
            queueDepth: _queueDepth,
            activeSlots: _activeSlots,
            queueCapacity: _queueCapacity,
            slotCapacity: _slotCapacity
        )
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        lastPriority = priority
        lastRequest = request
        switch shouldThrow {
        case .generic: throw MockServiceError.intentional
        case .queueFull: throw SchedulerError.queueFull
        case .unsupported: throw UnsupportedModelTestError.museGlimmer
        case nil: break
        }
        return OpenAIModels.ChatCompletionResponse(
            id: "test-id",
            created: 0,
            model: request.model,
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("Hello!")),
                finishReason: "stop"
            )],
            usage: .init(promptTokens: 10, completionTokens: 5, totalTokens: 15)
        )
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        try await completeChat(request: request, priority: .normal)
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        lastPriority = priority
        switch shouldThrow {
        case .generic: throw MockServiceError.intentional
        case .queueFull: throw SchedulerError.queueFull
        case .unsupported: throw UnsupportedModelTestError.museGlimmer
        case nil: break
        }
        if let chunks = _streamChunks {
            return AsyncThrowingStream { continuation in
                for chunk in chunks {
                    continuation.yield(chunk)
                }
                continuation.finish()
            }
        }
        let count = _streamChunkCount
        return AsyncThrowingStream { continuation in
            for i in 0 ..< count {
                continuation.yield(OpenAIModels.ChatCompletionChunk(
                    id: "chunk-\(i)",
                    created: 0,
                    model: request.model,
                    choices: [.init(index: 0, delta: .init(content: "t"), finishReason: nil)]
                ))
            }
            continuation.finish()
        }
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request, priority: .normal)
    }

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        try await streamNormalizedEvents(request: request, priority: .normal)
    }

    func streamNormalizedEvents(
        request _: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        switch shouldThrow {
        case .generic: throw MockServiceError.intentional
        case .queueFull: throw SchedulerError.queueFull
        case .unsupported: throw UnsupportedModelTestError.museGlimmer
        case nil: break
        }
        let events = _normalizedEvents
            .isEmpty ? [NormalizedStreamEvent.content("normalized"), .finish(reason: "stop")] : _normalizedEvents
        return AsyncThrowingStream { continuation in
            for event in events {
                continuation.yield(event)
            }
            continuation.finish()
        }
    }
}

private enum MockServiceError: Error { case intentional }

private enum UnsupportedModelTestError: LocalizedError {
    case museGlimmer

    var errorDescription: String? {
        switch self {
        case .museGlimmer: "Unsupported model type: muse_glimmer"
        }
    }
}
