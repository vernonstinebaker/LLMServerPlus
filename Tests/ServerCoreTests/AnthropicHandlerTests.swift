import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOEmbedded
import NIOHTTP1
@testable import ServerCore
import Testing

struct AnthropicHandlerTests {
    // MARK: - handleMessages (non-streaming)

    @Test("handleMessages maps system string to OpenAI system message")
    func handleMessagesSystemString() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))],
            system: .text("You are helpful.")
        )
        let body = try JSONCoding.encode(request)
        let (status, _, _) = await handler.handleMessages(body: body)
        #expect(status.code == 200)

        let received = await service.lastRequest
        #expect(received?.messages.first?.role == "system")
        if case let .text(t) = received?.messages.first?.content {
            #expect(t == "You are helpful.")
        } else {
            Issue.record("Expected .text system content")
        }
    }

    @Test("handleMessages maps system block array to OpenAI system message")
    func handleMessagesSystemBlocks() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))],
            system: .blocks([.init(type: "text", text: "Be concise.")])
        )
        let body = try JSONCoding.encode(request)
        let (status, _, _) = await handler.handleMessages(body: body)
        #expect(status.code == 200)

        let received = await service.lastRequest
        if case let .text(t) = received?.messages.first?.content {
            #expect(t == "Be concise.")
        } else {
            Issue.record("Expected .text system content from blocks")
        }
    }

    @Test("handleMessages maps stop-reason 'length' to 'max_tokens'")
    func handleMessagesStopReasonMapping() async throws {
        let service = MockHandlerModelService(finishReason: "length")
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let body = try JSONCoding.encode(request)
        let (_, json, _) = await handler.handleMessages(body: body)

        let responseData = Data(json.utf8)
        let response = try JSONCoding.decode(AnthropicModels.MessagesResponse.self, from: responseData)
        #expect(response.stopReason == "max_tokens")
    }

    @Test("handleMessages with missing body returns 400")
    func handleMessagesMissingBody() async {
        let handler = AnthropicHandler(modelService: MockHandlerModelService())
        let (status, json, _) = await handler.handleMessages(body: nil)
        #expect(status.code == 400)
        #expect(json.contains("Missing request body"))
    }

    @Test("handleMessages with invalid body returns 400")
    func handleMessagesInvalidBody() async {
        let handler = AnthropicHandler(modelService: MockHandlerModelService())
        let (status, _, _) = await handler.handleMessages(body: Data("{}".utf8))
        #expect(status.code == 400)
    }

    @Test("handleMessages propagates model errors as 500")
    func handleMessagesServiceError() async throws {
        let service = MockHandlerModelService(shouldThrow: true)
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let body = try JSONCoding.encode(request)
        let (status, json, _) = await handler.handleMessages(body: body)
        #expect(status.code == 500)
        #expect(json.contains("type"))
    }

    @Test("handleMessages passes temperature and topP through")
    func handleMessagesForwardsParameters() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 512,
            messages: [.init(role: "user", content: .text("Hi"))],
            temperature: 0.5,
            topP: 0.9
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleMessages(body: body)

        let received = await service.lastRequest
        #expect(received?.temperature == 0.5)
        #expect(received?.topP == 0.9)
        #expect(received?.maxTokens == 512)
    }

    @Test("handleMessages passes top_k through and does not invent min_p")
    func handleMessagesForwardsTopKOnly() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 512,
            messages: [.init(role: "user", content: .text("Hi"))],
            topK: 21
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleMessages(body: body)

        let received = await service.lastRequest
        #expect(received?.topK == 21)
        #expect(received?.minP == nil)
    }

    @Test("handleMessages passes explicit priority to service")
    func handleMessagesPassesPriority() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleMessages(body: body, priority: .high)

        #expect(await service.lastPriority == .high)
    }

    // MARK: - Tool forwarding

    @Test("handleMessages translates Anthropic tools to OpenAI tools")
    func handleMessagesTranslatesTool() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let inputSchema = JSONValue.object([
            "type": .string("object"),
            "properties": .object(["location": .object(["type": .string("string")])])
        ])
        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("What's the weather?"))],
            tools: [AnthropicModels.ToolDefinition(
                name: "get_weather",
                description: "Get weather",
                inputSchema: inputSchema
            )]
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleMessages(body: body)

        let received = await service.lastRequest
        #expect(received?.tools?.count == 1)
        #expect(received?.tools?.first?.function.name == "get_weather")
        #expect(received?.tools?.first?.function.description == "Get weather")
    }

    @Test("handleMessages maps toolChoice .auto to OpenAI .auto")
    func handleMessagesToolChoiceAuto() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))],
            toolChoice: .auto
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleMessages(body: body)

        let received = await service.lastRequest
        if case .auto = received?.toolChoice { } else {
            Issue.record("Expected toolChoice .auto")
        }
    }

    @Test("handleMessages maps toolChoice .any to OpenAI .required")
    func handleMessagesToolChoiceAny() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))],
            toolChoice: .any
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleMessages(body: body)

        let received = await service.lastRequest
        if case .required = received?.toolChoice { } else {
            Issue.record("Expected toolChoice .required")
        }
    }

    @Test("handleMessages maps toolChoice .specific to OpenAI specific")
    func handleMessagesToolChoiceSpecific() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))],
            toolChoice: .specific(.init(name: "my_tool"))
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleMessages(body: body)

        let received = await service.lastRequest
        if case let .specific(s) = received?.toolChoice {
            #expect(s.function.name == "my_tool")
        } else {
            Issue.record("Expected toolChoice .specific")
        }
    }

    @Test("handleMessages translates tool_calls response to Anthropic tool_use blocks")
    func handleMessagesToolCallsResponse() async throws {
        let service = MockHandlerModelService(toolCallsResponse: [
            OpenAIModels.ToolCall(
                id: "call_abc",
                function: OpenAIModels.FunctionCall(name: "get_weather", arguments: #"{"location":"London"}"#)
            )
        ])
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("What's the weather?"))]
        )
        let body = try JSONCoding.encode(request)
        let (status, json, _) = await handler.handleMessages(body: body)
        #expect(status.code == 200)

        let responseData = Data(json.utf8)
        let response = try JSONCoding.decode(AnthropicModels.MessagesResponse.self, from: responseData)
        #expect(response.stopReason == "tool_use")

        let toolUseBlock = response.content.first { block in
            if case .toolUse = block {
                return true
            }
            return false
        }
        guard case let .toolUse(tu) = toolUseBlock else {
            Issue.record("Expected tool_use content block")
            return
        }
        #expect(tu.id == "call_abc")
        #expect(tu.name == "get_weather")
        if case let .object(obj) = tu.input {
            if case let .string(loc) = obj["location"] {
                #expect(loc == "London")
            } else {
                Issue.record("Expected location string in tool input")
            }
        } else {
            Issue.record("Expected object in tool input")
        }
    }

    @Test("handleMessages translates multiple tool_calls response to multiple Anthropic tool_use blocks")
    func handleMessagesMultipleToolCallsResponse() async throws {
        let service = MockHandlerModelService(toolCallsResponse: [
            OpenAIModels.ToolCall(
                id: "call_weather",
                function: OpenAIModels.FunctionCall(name: "get_weather", arguments: #"{"location":"London"}"#)
            ),
            OpenAIModels.ToolCall(
                id: "call_time",
                function: OpenAIModels.FunctionCall(name: "get_time", arguments: #"{"timezone":"UTC"}"#)
            )
        ])
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("What's the weather and time?"))]
        )
        let body = try JSONCoding.encode(request)
        let (status, json, _) = await handler.handleMessages(body: body)
        #expect(status.code == 200)

        let responseData = Data(json.utf8)
        let response = try JSONCoding.decode(AnthropicModels.MessagesResponse.self, from: responseData)
        #expect(response.stopReason == "tool_use")

        let toolUseBlocks = response.content.compactMap { block -> AnthropicModels.ContentBlock.ToolUseBlock? in
            guard case let .toolUse(toolUse) = block else { return nil }
            return toolUse
        }
        #expect(toolUseBlocks.count == 2)
        #expect(toolUseBlocks.map(\.id) == ["call_weather", "call_time"])
        #expect(toolUseBlocks.map(\.name) == ["get_weather", "get_time"])
    }

    @Test("handleMessages translates message history with tool_use and tool_result blocks")
    func handleMessagesToolHistoryTranslation() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let messages: [AnthropicModels.Message] = [
            .init(role: "user", content: .text("What's the weather?")),
            .init(role: "assistant", content: .blocks([
                .toolUse(AnthropicModels.ContentBlock.ToolUseBlock(
                    id: "call_1",
                    name: "get_weather",
                    input: .object(["location": .string("Paris")])
                ))
            ])),
            .init(role: "user", content: .blocks([
                .toolResult(AnthropicModels.ContentBlock.ToolResultBlock(toolUseId: "call_1", content: "Sunny, 22°C"))
            ]))
        ]

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: messages
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleMessages(body: body)

        let received = await service.lastRequest
        let msgs = received?.messages ?? []

        let assistantMsg = msgs.first(where: { $0.role == "assistant" })
        #expect(assistantMsg?.toolCalls?.first?.id == "call_1")
        #expect(assistantMsg?.toolCalls?.first?.function.name == "get_weather")

        let toolResultMsg = msgs.first(where: { $0.role == "tool" })
        #expect(toolResultMsg?.toolCallId == "call_1")
        if case let .text(content) = toolResultMsg?.content {
            #expect(content == "Sunny, 22°C")
        } else {
            Issue.record("Expected text content for tool result")
        }
    }

    // MARK: - 429 for queueFull (non-streaming)

    @Test("handleMessages returns 429 when queue is full")
    func handleMessagesQueueFull() async throws {
        let service = MockHandlerModelService(shouldThrow: true, throwQueueFull: true)
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let body = try JSONCoding.encode(request)
        let (status, json, _) = await handler.handleMessages(body: body)
        #expect(status.code == 429)
        #expect(json.contains("queue"))
    }

    @Test("handleMessages 429 includes Retry-After header")
    func handleMessagesQueueFullRetryAfter() async throws {
        let service = MockHandlerModelService(shouldThrow: true, throwQueueFull: true)
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let body = try JSONCoding.encode(request)
        let (status, _, headers) = await handler.handleMessages(body: body)
        #expect(status.code == 429)
        let retryAfter = headers.first(where: { $0.0.lowercased() == "retry-after" })
        #expect(retryAfter != nil)
        let seconds = Int(retryAfter?.1 ?? "")
        #expect(seconds != nil)
        #expect(try #require(seconds) > 0)
    }

    @Test("rate limiter 429 body contains rate_limit_error type")
    func handleMessagesQueueFullErrorBody() async throws {
        let service = MockHandlerModelService(shouldThrow: true, throwQueueFull: true)
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let body = try JSONCoding.encode(request)
        let (_, json, _) = await handler.handleMessages(body: body)
        #expect(json.contains("rate_limit_error"))
    }

    @Test("handleMessages returns 404 for modelNotFound error")
    func handleMessagesModelNotFound() async throws {
        let service = MockHandlerModelService(customError: MLXServiceError.modelNotFound("missing-model"))
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "missing-model",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let body = try JSONCoding.encode(request)
        let (status, json, _) = await handler.handleMessages(body: body)
        #expect(status == .notFound)
        #expect(json.contains("not_found_error"))
        #expect(json.contains("missing-model"))
    }

    // MARK: - Backpressure headers

    @Test("handleMessages success includes X-Queue-Depth header")
    func handleMessagesSuccessQueueDepthHeader() async throws {
        let service = MockHandlerModelService(queueDepth: 2, activeSlots: 1)
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let body = try JSONCoding.encode(request)
        let (_, _, headers) = await handler.handleMessages(body: body)
        let header = headers.first(where: { $0.0 == "X-Queue-Depth" })
        #expect(header?.1 == "2")
    }

    @Test("handleMessages success includes X-Queue-Max header")
    func handleMessagesSuccessQueueMaxHeader() async throws {
        let service = MockHandlerModelService(queueCapacity: 10)
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let body = try JSONCoding.encode(request)
        let (_, _, headers) = await handler.handleMessages(body: body)
        let header = headers.first(where: { $0.0 == "X-Queue-Max" })
        #expect(header?.1 == "10")
    }

    @Test("handleMessages success includes X-Max-Slots header")
    func handleMessagesSuccessMaxSlotsHeader() async throws {
        let service = MockHandlerModelService(slotCapacity: 3)
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let body = try JSONCoding.encode(request)
        let (_, _, headers) = await handler.handleMessages(body: body)
        let header = headers.first(where: { $0.0 == "X-Max-Slots" })
        #expect(header?.1 == "3")
    }

    // MARK: - handleMessagesStream (streaming)

    private final class ContextAnchorHandler: ChannelInboundHandler {
        typealias InboundIn = ByteBuffer
    }

    @Test("handleMessagesStream returns zero usage on invalid body")
    func handleMessagesStreamReturnsNilOnInvalidBody() async throws {
        let handler = AnthropicHandler(modelService: MockHandlerModelService())
        let loop = EmbeddedEventLoop()
        let channel = EmbeddedChannel(loop: loop)
        try channel.pipeline.syncOperations.addHandler(ContextAnchorHandler(), name: "anchor")
        let context = try channel.pipeline.syncOperations.context(name: "anchor")

        let usage = await handler.handleMessagesStream(
            body: Data("{}".utf8),
            context: NIOLoopBound(context, eventLoop: loop),
            eventLoop: loop,
            corsHeaders: []
        )

        #expect(usage.promptTokens == nil)
        #expect(usage.completionTokens == nil)
        #expect(!usage.cancelled)
        _ = try channel.finish()
    }

    @Test("handleMessagesStream returns 404 JSON error for modelNotFound")
    func handleMessagesStreamModelNotFound() async throws {
        let service = MockHandlerModelService(streamError: MLXServiceError.modelNotFound("missing-stream"))
        let handler = AnthropicHandler(modelService: service)
        let (channel, context, loop) = try await makeAsyncAnchorChannel()

        let request = AnthropicModels.MessagesRequest(
            model: "missing-stream",
            maxTokens: 64,
            messages: [.init(role: "user", content: .text("Hello"))],
            stream: true
        )
        let result = try await handler.handleMessagesStreamResult(
            body: JSONCoding.encode(request),
            context: context,
            eventLoop: loop,
            corsHeaders: []
        )

        #expect(result.status == .notFound)
        #expect(!result.usage.cancelled)
        let (status, body) = try await readAllOutbound(channel: channel)
        #expect(status == .notFound)
        #expect(body.contains("not_found_error"))
        #expect(body.contains("missing-stream"))
    }

    @Test("handleMessagesStream preserves multi-chunk tool arguments and trailing usage")
    func handleMessagesStreamMultiChunkToolCallsAndTrailingUsage() async throws {
        let chunks: [OpenAIModels.ChatCompletionChunk] = [
            .init(id: "c1", created: 0, model: "m", choices: [.init(index: 0, delta: .init(role: "assistant"))]),
            .init(id: "c1", created: 0, model: "m", choices: [.init(index: 0, delta: .init(toolCalls: [
                .init(index: 0, id: "call_1", function: .init(name: "get_weather", arguments: #"{"loc"#))
            ]))]),
            .init(id: "c1", created: 0, model: "m", choices: [.init(index: 0, delta: .init(toolCalls: [
                .init(index: 0, id: "", function: .init(name: "", arguments: #"ation":"Paris"}"#)),
                .init(index: 1, id: "call_2", function: .init(name: "get_time", arguments: #"{"tz":"#))
            ]))]),
            .init(id: "c1", created: 0, model: "m", choices: [.init(index: 0, delta: .init(toolCalls: [
                .init(index: 1, id: "", function: .init(name: "", arguments: #""UTC"}"#))
            ]))]),
            .init(id: "c1", created: 0, model: "m", choices: [
                .init(index: 0, delta: .init(), finishReason: "tool_calls")
            ]),
            .init(
                id: "c1",
                created: 0,
                model: "m",
                choices: [],
                usage: .init(promptTokens: 17, completionTokens: 9, totalTokens: 26)
            )
        ]
        let service = MockHandlerModelService(streamChunks: chunks)
        let handler = AnthropicHandler(modelService: service)
        let (channel, context, loop) = try await makeAsyncAnchorChannel()

        let request = AnthropicModels.MessagesRequest(
            model: "m",
            maxTokens: 64,
            messages: [.init(role: "user", content: .text("Weather and time"))],
            stream: true
        )
        let result = try await handler.handleMessagesStreamResult(
            body: JSONCoding.encode(request),
            context: context,
            eventLoop: loop,
            corsHeaders: []
        )

        #expect(result.status == .ok)
        #expect(result.usage.promptTokens == 17)
        #expect(result.usage.completionTokens == 9)

        let (status, raw) = try await readAllOutbound(channel: channel)
        #expect(status == .ok)
        let payloads = ssePayloads(from: raw)
        let deltas = payloads.compactMap {
            try? JSONCoding.decode(AnthropicModels.StreamEvent.ContentBlockDeltaEvent.self, from: Data($0.utf8))
        }
        #expect(deltas.count == 2)
        #expect(deltas[0].index == 1)
        #expect(deltas[0].delta.partialJson == #"{"location":"Paris"}"#)
        #expect(deltas[1].index == 2)
        #expect(deltas[1].delta.partialJson == #"{"tz":"UTC"}"#)

        let messageDelta = try #require(payloads.compactMap {
            try? JSONCoding.decode(AnthropicModels.StreamEvent.MessageDeltaEvent.self, from: Data($0.utf8))
        }.first { $0.type == "message_delta" })
        #expect(messageDelta.delta.stopReason == "tool_use")
        #expect(messageDelta.usage?.inputTokens == 17)
        #expect(messageDelta.usage?.outputTokens == 9)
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

private actor MockHandlerModelService: ModelService {
    private(set) var lastRequest: OpenAIModels.ChatCompletionRequest?
    private(set) var lastPriority: RequestPriority?
    let finishReason: String
    let shouldThrow: Bool
    let throwQueueFull: Bool
    let customError: (any Error)?
    let streamError: (any Error)?
    let toolCallsResponse: [OpenAIModels.ToolCall]?
    let _queueDepth: Int
    let _activeSlots: Int
    let _queueCapacity: Int
    let _slotCapacity: Int
    let _streamChunks: [OpenAIModels.ChatCompletionChunk]

    init(
        finishReason: String = "stop",
        shouldThrow: Bool = false,
        throwQueueFull: Bool = false,
        customError: (any Error)? = nil,
        streamError: (any Error)? = nil,
        toolCallsResponse: [OpenAIModels.ToolCall]? = nil,
        queueDepth: Int = 0,
        activeSlots: Int = 0,
        queueCapacity: Int = 0,
        slotCapacity: Int = 0,
        streamChunks: [OpenAIModels.ChatCompletionChunk] = []
    ) {
        self.finishReason = finishReason
        self.shouldThrow = shouldThrow
        self.throwQueueFull = throwQueueFull
        self.customError = customError
        self.streamError = streamError
        self.toolCallsResponse = toolCallsResponse
        _queueDepth = queueDepth
        _activeSlots = activeSlots
        _queueCapacity = queueCapacity
        _slotCapacity = slotCapacity
        _streamChunks = streamChunks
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
        if throwQueueFull {
            throw SchedulerError.queueFull
        }
        if shouldThrow {
            throw MockError.intentional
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
        if !_streamChunks.isEmpty {
            return AsyncThrowingStream { continuation in
                for chunk in _streamChunks {
                    continuation.yield(chunk)
                }
                continuation.finish()
            }
        }
        return AsyncThrowingStream { $0.finish() }
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request, priority: .normal)
    }
}

private enum MockError: Error { case intentional }
