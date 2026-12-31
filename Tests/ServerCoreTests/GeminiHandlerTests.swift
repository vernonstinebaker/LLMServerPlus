import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOEmbedded
import NIOHTTP1
@testable import ServerCore
import Testing

struct GeminiHandlerTests {
    // MARK: - handleGenerateContent (non-streaming)

    @Test("handleGenerateContent translates user message and returns text response")
    func handleGenerateContentBasic() async throws {
        let service = MockGeminiModelService()
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hello")])]
        )
        let body = try JSONCoding.encode(request)
        let (status, json, _) = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        #expect(status.code == 200)

        let received = await service.lastRequest
        #expect(received?.model == "gemini-pro")
        #expect(received?.messages.first?.role == "user")
        if case let .text(t) = received?.messages.first?.content {
            #expect(t == "Hello")
        } else {
            Issue.record("Expected .text content")
        }

        let response = try JSONCoding.decode(GeminiModels.GenerateContentResponse.self, from: Data(json.utf8))
        let text = response.candidates?.first?.content?.parts.first?.text
        #expect(text == "Hello!")
    }

    @Test("handleGenerateContent maps system_instruction to OpenAI system message")
    func handleGenerateContentSystemInstruction() async throws {
        let service = MockGeminiModelService()
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])],
            systemInstruction: GeminiModels.Content(role: nil, parts: [GeminiModels.Part(text: "Be concise.")])
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        let received = await service.lastRequest
        let systemMsg = received?.messages.first { $0.role == "system" }
        #expect(systemMsg != nil)
        if case let .text(t) = systemMsg?.content {
            #expect(t == "Be concise.")
        } else {
            Issue.record("Expected system .text content")
        }
    }

    @Test("handleGenerateContent maps model role to assistant")
    func handleGenerateContentModelRole() async throws {
        let service = MockGeminiModelService()
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [
                GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hello")]),
                GeminiModels.Content(role: "model", parts: [GeminiModels.Part(text: "Hi there")]),
                GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "How are you?")])
            ]
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        let received = await service.lastRequest
        let roles = received?.messages.map(\.role)
        #expect(roles == ["user", "assistant", "user"])
    }

    @Test("handleGenerateContent maps finish_reason stop to STOP")
    func handleGenerateContentFinishReasonStop() async throws {
        let service = MockGeminiModelService(finishReason: "stop")
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (_, json, _) = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        let response = try JSONCoding.decode(GeminiModels.GenerateContentResponse.self, from: Data(json.utf8))
        #expect(response.candidates?.first?.finishReason == "STOP")
    }

    @Test("handleGenerateContent maps finish_reason length to MAX_TOKENS")
    func handleGenerateContentFinishReasonLength() async throws {
        let service = MockGeminiModelService(finishReason: "length")
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (_, json, _) = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        let response = try JSONCoding.decode(GeminiModels.GenerateContentResponse.self, from: Data(json.utf8))
        #expect(response.candidates?.first?.finishReason == "MAX_TOKENS")
    }

    @Test("handleGenerateContent maps usageMetadata from response")
    func handleGenerateContentUsageMetadata() async throws {
        let service = MockGeminiModelService()
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (_, json, _) = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        let response = try JSONCoding.decode(GeminiModels.GenerateContentResponse.self, from: Data(json.utf8))
        #expect(response.usageMetadata?.promptTokenCount == 10)
        #expect(response.usageMetadata?.candidatesTokenCount == 5)
        #expect(response.usageMetadata?.totalTokenCount == 15)
    }

    @Test("handleGenerateContent maps multiple tool calls to multiple functionCall parts")
    func handleGenerateContentMultipleToolCalls() async throws {
        let service = MockGeminiModelService(toolCallsResponse: [
            .init(
                id: "call_weather",
                function: .init(name: "get_weather", arguments: #"{"location":"London"}"#)
            ),
            .init(
                id: "call_time",
                function: .init(name: "get_time", arguments: #"{"timezone":"UTC"}"#)
            )
        ])
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (status, json, _) = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        #expect(status.code == 200)

        let response = try JSONCoding.decode(GeminiModels.GenerateContentResponse.self, from: Data(json.utf8))
        let parts = response.candidates?.first?.content?.parts ?? []
        #expect(parts.count == 2)
        #expect(parts[0].functionCall?.name == "get_weather")
        #expect(parts[1].functionCall?.name == "get_time")
    }

    @Test("handleGenerateContent forwards generationConfig parameters")
    func handleGenerateContentForwardsConfig() async throws {
        let service = MockGeminiModelService()
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])],
            generationConfig: GeminiModels.GenerationConfig(temperature: 0.3, topP: 0.8, maxOutputTokens: 128)
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        let received = await service.lastRequest
        #expect(received?.temperature == 0.3)
        #expect(received?.topP == 0.8)
        #expect(received?.maxTokens == 128)
    }

    @Test("handleGenerateContent passes explicit priority to service")
    func handleGenerateContentPassesPriority() async throws {
        let service = MockGeminiModelService()
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleGenerateContent(model: "gemini-pro", body: body, priority: .low)

        #expect(await service.lastPriority == .low)
    }

    @Test("handleGenerateContent returns 400 for missing body")
    func handleGenerateContentMissingBody() async {
        let handler = GeminiHandler(modelService: MockGeminiModelService())
        let (status, json, _) = await handler.handleGenerateContent(model: "gemini-pro", body: nil)
        #expect(status.code == 400)
        #expect(json.contains("Missing request body"))
    }

    @Test("handleGenerateContent returns 400 for invalid body")
    func handleGenerateContentInvalidBody() async {
        let handler = GeminiHandler(modelService: MockGeminiModelService())
        let (status, _, _) = await handler.handleGenerateContent(model: "gemini-pro", body: Data("{}".utf8))
        #expect(status.code == 400)
    }

    @Test("handleGenerateContent returns 500 on service error")
    func handleGenerateContentServiceError() async throws {
        let service = MockGeminiModelService(shouldThrow: true)
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (status, json, _) = await handler.handleGenerateContent(model: "gemini-pro", body: body)
        #expect(status.code == 500)
        #expect(json.contains(#""code":500"#))
        #expect(json.contains(#""status":"INTERNAL""#))
    }

    @Test("handleGenerateContent returns 404 with NOT_FOUND status for modelNotFound")
    func handleGenerateContentModelNotFound() async throws {
        let service = MockGeminiModelService(customError: MLXServiceError.modelNotFound("missing-gemini"))
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (status, json, _) = await handler.handleGenerateContent(model: "missing-gemini", body: body)
        #expect(status == .notFound)
        #expect(json.contains(#""code":404"#))
        #expect(json.contains(#""status":"NOT_FOUND""#))
        #expect(json.contains("missing-gemini"))
    }

    // MARK: - 429 for queueFull (non-streaming)

    @Test("handleGenerateContent returns 429 when queue is full")
    func handleGenerateContentQueueFull() async throws {
        let service = MockGeminiModelService(shouldThrowQueueFull: true)
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (status, json, _) = await handler.handleGenerateContent(model: "gemini-pro", body: body)
        #expect(status.code == 429)
        #expect(json.contains("queue"))
        #expect(json.contains(#""code":429"#))
        #expect(json.contains(#""status":"RESOURCE_EXHAUSTED""#))
    }

    @Test("handleGenerateContent 429 includes Retry-After header")
    func handleGenerateContentQueueFullRetryAfter() async throws {
        let service = MockGeminiModelService(shouldThrowQueueFull: true)
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (status, _, headers) = await handler.handleGenerateContent(model: "gemini-pro", body: body)
        #expect(status.code == 429)
        let retryAfter = headers.first(where: { $0.0.lowercased() == "retry-after" })
        #expect(retryAfter != nil)
        let seconds = Int(retryAfter?.1 ?? "")
        #expect(seconds != nil)
        #expect(try #require(seconds) > 0)
    }

    // MARK: - Backpressure headers

    @Test("handleGenerateContent success includes X-Queue-Depth header")
    func handleGenerateContentQueueDepthHeader() async throws {
        let service = MockGeminiModelService(queueDepth: 3, activeSlots: 1)
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (_, _, headers) = await handler.handleGenerateContent(model: "gemini-pro", body: body)
        let header = headers.first(where: { $0.0 == "X-Queue-Depth" })
        #expect(header?.1 == "3")
    }

    @Test("handleGenerateContent success includes X-Queue-Max header")
    func handleGenerateContentQueueMaxHeader() async throws {
        let service = MockGeminiModelService(queueCapacity: 15)
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (_, _, headers) = await handler.handleGenerateContent(model: "gemini-pro", body: body)
        let header = headers.first(where: { $0.0 == "X-Queue-Max" })
        #expect(header?.1 == "15")
    }

    @Test("handleGenerateContent success includes X-Max-Slots header")
    func handleGenerateContentMaxSlotsHeader() async throws {
        let service = MockGeminiModelService(slotCapacity: 2)
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (_, _, headers) = await handler.handleGenerateContent(model: "gemini-pro", body: body)
        let header = headers.first(where: { $0.0 == "X-Max-Slots" })
        #expect(header?.1 == "2")
    }

    // MARK: - handleStreamGenerateContent (streaming)

    private final class ContextAnchorHandler: ChannelInboundHandler {
        typealias InboundIn = ByteBuffer
    }

    @Test("handleStreamGenerateContent returns 404 JSON error for modelNotFound")
    func handleStreamGenerateContentModelNotFound() async throws {
        let service = MockGeminiModelService(streamError: MLXServiceError.modelNotFound("missing-gemini"))
        let handler = GeminiHandler(modelService: service)
        let (channel, context, loop) = try await makeAsyncAnchorChannel()
        let body = try JSONCoding.encode(GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        ))

        let result = await handler.handleStreamGenerateContentResult(
            model: "missing-gemini",
            body: body,
            context: context,
            eventLoop: loop,
            corsHeaders: []
        )

        #expect(result.status == .notFound)
        let (status, raw) = try await readAllOutbound(channel: channel)
        #expect(status == .notFound)
        #expect(raw.contains(#""code":404"#))
        #expect(raw.contains(#""status":"NOT_FOUND""#))
    }

    @Test("handleStreamGenerateContent propagates stream-open errors instead of swallowing")
    func handleStreamGenerateContentPropagatesStreamOpenError() async throws {
        let service = MockGeminiModelService(streamError: MockGeminiError.intentional)
        let handler = GeminiHandler(modelService: service)
        let (channel, context, loop) = try await makeAsyncAnchorChannel()
        let body = try JSONCoding.encode(GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        ))

        let result = await handler.handleStreamGenerateContentResult(
            model: "gemini-pro",
            body: body,
            context: context,
            eventLoop: loop,
            corsHeaders: []
        )

        #expect(result.status == .internalServerError)
        let (status, raw) = try await readAllOutbound(channel: channel)
        #expect(status == .internalServerError)
        #expect(raw.contains(#""code":500"#))
        #expect(raw.contains(#""status":"INTERNAL""#))
    }

    @Test("handleStreamGenerateContent maps length to MAX_TOKENS and emits trailing usageMetadata")
    func handleStreamGenerateContentLengthAndUsageMetadata() async throws {
        let service = MockGeminiModelService(streamChunks: [
            .init(
                id: "g1",
                created: 0,
                model: "gemini-pro",
                choices: [.init(index: 0, delta: .init(content: "partial"), finishReason: nil)]
            ),
            .init(
                id: "g1",
                created: 0,
                model: "gemini-pro",
                choices: [.init(index: 0, delta: .init(), finishReason: "length")]
            ),
            .init(
                id: "g1",
                created: 0,
                model: "gemini-pro",
                choices: [],
                usage: .init(promptTokens: 11, completionTokens: 6, totalTokens: 17)
            )
        ])
        let handler = GeminiHandler(modelService: service)
        let (channel, context, loop) = try await makeAsyncAnchorChannel()
        let body = try JSONCoding.encode(GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        ))

        let result = await handler.handleStreamGenerateContentResult(
            model: "gemini-pro",
            body: body,
            context: context,
            eventLoop: loop,
            corsHeaders: []
        )

        #expect(result.status == .ok)
        #expect(result.usage.promptTokens == 11)
        #expect(result.usage.completionTokens == 6)

        let (status, raw) = try await readAllOutbound(channel: channel)
        #expect(status == .ok)
        let chunks = ssePayloads(from: raw).compactMap {
            try? JSONCoding.decode(GeminiModels.StreamChunk.self, from: Data($0.utf8))
        }
        let finalChunk = try #require(chunks.last)
        #expect(finalChunk.candidates?.first?.finishReason == "MAX_TOKENS")
        #expect(finalChunk.usageMetadata?.promptTokenCount == 11)
        #expect(finalChunk.usageMetadata?.candidatesTokenCount == 6)
        #expect(finalChunk.usageMetadata?.totalTokenCount == 17)
    }

    private func makeAsyncAnchorChannel() async throws -> (
        NIOAsyncTestingChannel,
        NIOLoopBound<ChannelHandlerContext>,
        EventLoop
    ) {
        let loop = NIOAsyncTestingEventLoop()
        let channel = try await NIOAsyncTestingChannel(loop: loop) { channel in
            try channel.pipeline.syncOperations.addHandler(ContextAnchorHandler(), name: "anchor")
        }
        let addr = try SocketAddress(ipAddress: "127.0.0.1", port: 8080)
        let bound = try await loop.executeInContext {
            channel.connect(to: addr, promise: nil)
            let context = try channel.pipeline.syncOperations.context(name: "anchor")
            return NIOLoopBound(context, eventLoop: loop)
        }
        return (channel, bound, loop)
    }

    private func readAllOutbound(channel: NIOAsyncTestingChannel) async throws -> (HTTPResponseStatus?, String) {
        var status: HTTPResponseStatus?
        var body = ""
        let deadline = ContinuousClock.now + .milliseconds(500)
        var sawEnd = false
        while ContinuousClock.now < deadline, !sawEnd {
            try await Task.sleep(nanoseconds: 5_000_000)
            while let part = try await channel.readOutbound(as: HTTPServerResponsePart.self) {
                switch part {
                case let .head(head):
                    status = head.status
                case let .body(.byteBuffer(buf)):
                    var mutable = buf
                    body += mutable.readString(length: mutable.readableBytes) ?? ""
                case .body(.fileRegion):
                    break
                case .end:
                    sawEnd = true
                }
            }
        }
        return (status, body)
    }

    private func ssePayloads(from raw: String) -> [String] {
        raw.split(separator: "\n")
            .filter { $0.hasPrefix("data: ") && !$0.hasPrefix("data: [DONE]") }
            .map { String($0.dropFirst("data: ".count)) }
    }
}

// MARK: - Mock

private actor MockGeminiModelService: ModelService {
    private(set) var lastRequest: OpenAIModels.ChatCompletionRequest?
    private(set) var lastPriority: RequestPriority?
    let finishReason: String
    let shouldThrow: Bool
    let shouldThrowQueueFull: Bool
    let customError: (any Error)?
    let streamError: (any Error)?
    let streamChunks: [OpenAIModels.ChatCompletionChunk]
    let toolCallsResponse: [OpenAIModels.ToolCall]?
    let _queueDepth: Int
    let _activeSlots: Int
    let _queueCapacity: Int
    let _slotCapacity: Int

    init(
        finishReason: String = "stop",
        shouldThrow: Bool = false,
        shouldThrowQueueFull: Bool = false,
        customError: (any Error)? = nil,
        streamError: (any Error)? = nil,
        streamChunks: [OpenAIModels.ChatCompletionChunk] = [],
        toolCallsResponse: [OpenAIModels.ToolCall]? = nil,
        queueDepth: Int = 0,
        activeSlots: Int = 0,
        queueCapacity: Int = 0,
        slotCapacity: Int = 0
    ) {
        self.finishReason = finishReason
        self.shouldThrow = shouldThrow
        self.shouldThrowQueueFull = shouldThrowQueueFull
        self.customError = customError
        self.streamError = streamError
        self.streamChunks = streamChunks
        self.toolCallsResponse = toolCallsResponse
        _queueDepth = queueDepth
        _activeSlots = activeSlots
        _queueCapacity = queueCapacity
        _slotCapacity = slotCapacity
    }

    func listModels() async -> [ModelInfo] {
        []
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
        lastRequest = request
        lastPriority = priority
        if let customError {
            throw customError
        }
        if shouldThrowQueueFull {
            throw SchedulerError.queueFull
        }
        if shouldThrow {
            throw MockGeminiError.intentional
        }
        let effectiveFinishReason = toolCallsResponse != nil ? "tool_calls" : finishReason
        return OpenAIModels.ChatCompletionResponse(
            id: "test-id",
            created: 0,
            model: request.model,
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("Hello!"), toolCalls: toolCallsResponse),
                finishReason: effectiveFinishReason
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
        lastRequest = request
        lastPriority = priority
        if let streamError {
            throw streamError
        }
        let chunks = streamChunks
        return AsyncThrowingStream { continuation in
            for chunk in chunks {
                continuation.yield(chunk)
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
}

private enum MockGeminiError: Error { case intentional }
