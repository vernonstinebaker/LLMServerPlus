import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOEmbedded
import NIOHTTP1
@testable import ServerCore
import Testing

struct RequestHandlerTests {
    @Test("health route responds 200 without rate limiter")
    func healthRouteResponds200() async throws {
        let channel = try await makeChannel(rateLimiter: nil)
        try await sendRequest(channel: channel, method: .GET, uri: "/health")
        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
    }

    @Test("rate limiter allows requests within limit")
    func rateLimiterAllowsWithinLimit() async throws {
        let limiter = RateLimiter(maxRequests: 2, windowSeconds: 60)
        let channel = try await makeChannel(rateLimiter: limiter)
        try await sendRequest(channel: channel, method: .GET, uri: "/health")
        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
    }

    @Test("rate limiter returns 429 when limit exceeded")
    func rateLimiterReturns429WhenExceeded() async throws {
        let limiter = RateLimiter(maxRequests: 1, windowSeconds: 60)
        _ = await limiter.allow()

        let channel = try await makeChannel(rateLimiter: limiter)
        try await sendRequest(channel: channel, method: .GET, uri: "/health")
        let status = try await pollStatus(channel: channel)
        #expect(status == .tooManyRequests)
    }

    @Test("rate limiter 429 body contains rate_limit_error type")
    func rateLimiter429BodyContainsErrorType() async throws {
        let limiter = RateLimiter(maxRequests: 1, windowSeconds: 60)
        _ = await limiter.allow()

        let channel = try await makeChannel(rateLimiter: limiter)
        try await sendRequest(channel: channel, method: .GET, uri: "/health")
        let body = try await pollBody(channel: channel)
        #expect(body.contains("rate_limit_error"))
    }

    @Test("nil rate limiter does not gate requests")
    func nilRateLimiterDoesNotGateRequests() async throws {
        for _ in 0 ..< 3 {
            let channel = try await makeChannel(rateLimiter: nil)
            try await sendRequest(channel: channel, method: .GET, uri: "/health")
            let status = try await pollStatus(channel: channel)
            #expect(status == .ok)
        }
    }

    @Test("GET /v1/diagnostics/cache dispatches and returns 200")
    func diagnosticsCacheRouteResponds200() async throws {
        let channel = try await makeChannel(rateLimiter: nil)
        try await sendRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/cache")
        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
    }

    @Test("GET /v1/diagnostics/cache body contains hits field")
    func diagnosticsCacheBodyContainsHits() async throws {
        let channel = try await makeChannel(rateLimiter: nil)
        try await sendRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/cache")
        let body = try await pollBody(channel: channel)
        #expect(body.contains("hits"))
    }

    @Test("GET /v1/diagnostics/cache body contains explicit session and prefix counters")
    func diagnosticsCacheBodyContainsExplicitCounters() async throws {
        let channel = try await makeChannel(rateLimiter: nil)
        try await sendRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/cache")
        let body = try await pollBody(channel: channel)
        #expect(body.contains("sessionCacheHits"))
        #expect(body.contains("sessionCacheMisses"))
        #expect(body.contains("prefixCacheHits"))
        #expect(body.contains("prefixCacheMisses"))
    }

    @Test("GET /v1/diagnostics/distributed dispatches and returns 200")
    func diagnosticsDistributedRouteResponds200() async throws {
        let channel = try await makeChannel(rateLimiter: nil)
        try await sendRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/distributed")
        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
    }

    @Test("GET /v1/diagnostics/distributed body contains effectiveMode")
    func diagnosticsDistributedBodyContainsEffectiveMode() async throws {
        let channel = try await makeChannel(rateLimiter: nil)
        try await sendRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/distributed")
        let body = try await pollBody(channel: channel)
        #expect(body.contains("effectiveMode"))
        #expect(body.contains("local-only"))
    }

    @Test("embeddings route forwards X-Request-Priority to model service")
    func embeddingsRouteForwardsRequestPriorityHeader() async throws {
        let modelService = StubModelService()
        let channel = try await makeChannel(rateLimiter: nil, modelService: modelService)
        let body = try JSONCoding.encode(OpenAIModels.EmbeddingRequest(
            model: "embed-model",
            input: .multiple(["a", "b"])
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/embeddings",
            headers: [("Content-Type", "application/json"), ("X-Request-Priority", "high")],
            body: body
        )

        let status = try await pollStatus(channel: channel)
        let responseBody = try await pollBody(channel: channel)
        #expect(status == .ok)
        #expect(await modelService.lastEmbeddingPriority == .high)
        #expect(responseBody.contains("embed-model"))
    }

    @Test("chat completions route forwards X-Request-Priority to model service")
    func chatCompletionsRouteForwardsRequestPriorityHeader() async throws {
        let modelService = StubModelService()
        let channel = try await makeChannel(rateLimiter: nil, modelService: modelService)
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("X-Request-Priority", "high")],
            body: body
        )

        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
        #expect(await modelService.lastPriority == .high)
    }

    @Test("anthropic route forwards X-Request-Priority to model service")
    func anthropicRouteForwardsRequestPriorityHeader() async throws {
        let modelService = StubModelService()
        let channel = try await makeChannel(rateLimiter: nil, modelService: modelService)
        let body = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 16,
            messages: [.init(role: "user", content: .text("hi"))]
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/messages",
            headers: [("Content-Type", "application/json"), ("X-Request-Priority", "low")],
            body: body
        )

        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
        #expect(await modelService.lastPriority == .low)
    }

    @Test("gemini route forwards X-Request-Priority to model service")
    func geminiRouteForwardsRequestPriorityHeader() async throws {
        let modelService = StubModelService()
        let channel = try await makeChannel(rateLimiter: nil, modelService: modelService)
        let body = try JSONCoding.encode(GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "hi")])]
        ))

        try await sendRequest(
            channel: channel,
            method: .POST,
            uri: "/v1beta/models/gemini-pro:generateContent",
            headers: [("Content-Type", "application/json"), ("X-Request-Priority", "high")],
            body: body
        )

        let status = try await pollStatus(channel: channel)
        #expect(status == .ok)
        #expect(await modelService.lastPriority == .high)
    }
}

// MARK: - Helpers

private func makeChannel(
    rateLimiter: RateLimiter?,
    modelService: StubModelService = StubModelService()
) async throws -> NIOAsyncTestingChannel {
    let loop = NIOAsyncTestingEventLoop()
    let config = ServerConfig(port: 8080, listenHost: "127.0.0.1")
    let channel = try await NIOAsyncTestingChannel(loop: loop) { channel in
        let handler = RequestHandler(
            modelService: modelService,
            config: config,
            eventLoop: loop,
            mcpService: nil,
            rateLimiter: rateLimiter
        )
        try channel.pipeline.syncOperations.addHandler(handler)
    }
    let addr = try SocketAddress(ipAddress: "127.0.0.1", port: 8080)
    try await loop.executeInContext {
        channel.connect(to: addr, promise: nil)
    }
    return channel
}

private func sendRequest(
    channel: NIOAsyncTestingChannel,
    method: HTTPMethod,
    uri: String,
    headers: [(String, String)] = [],
    body: Data? = nil
) async throws {
    var head = HTTPRequestHead(version: .http1_1, method: method, uri: uri)
    head.headers.add(name: "Host", value: "localhost")
    for (name, value) in headers {
        head.headers.add(name: name, value: value)
    }
    try await channel.writeInbound(HTTPServerRequestPart.head(head))
    if let body {
        var buffer = ByteBufferAllocator().buffer(capacity: body.count)
        buffer.writeBytes(body)
        try await channel.writeInbound(HTTPServerRequestPart.body(.init(buffer: buffer)))
    }
    try await channel.writeInbound(HTTPServerRequestPart.end(nil))
}

private func pollStatus(channel: NIOAsyncTestingChannel, timeoutMs: Int = 1000) async throws -> HTTPResponseStatus? {
    let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
    while ContinuousClock.now < deadline {
        try await Task.sleep(nanoseconds: 5_000_000)
        if let part = try await channel.readOutbound(as: HTTPServerResponsePart.self) {
            if case let .head(head) = part { return head.status }
        }
    }
    return nil
}

private func pollBody(channel: NIOAsyncTestingChannel, timeoutMs: Int = 1000) async throws -> String {
    let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
    while ContinuousClock.now < deadline {
        try await Task.sleep(nanoseconds: 5_000_000)
        while let part = try await channel.readOutbound(as: HTTPServerResponsePart.self) {
            if case let .body(body) = part {
                if case var .byteBuffer(buf) = body {
                    return buf.readString(length: buf.readableBytes) ?? ""
                }
            }
        }
    }
    return ""
}

private actor StubModelService: ModelService {
    private(set) var lastPriority: RequestPriority?
    private(set) var lastEmbeddingPriority: RequestPriority?

    func listModels() async -> [ModelInfo] {
        []
    }

    func createEmbeddings(
        request: OpenAIModels.EmbeddingRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.EmbeddingResponse {
        lastEmbeddingPriority = priority
        return OpenAIModels.EmbeddingResponse(
            data: request.input.values.indices.map { index in
                .init(embedding: [Float(index)], index: index)
            },
            model: request.model,
            usage: .init(
                promptTokens: request.input.values.count,
                completionTokens: 0,
                totalTokens: request.input.values.count
            )
        )
    }

    func queueDepth() async -> Int {
        0
    }

    func activeSlotCount() async -> Int {
        0
    }

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        lastPriority = priority
        return OpenAIModels.ChatCompletionResponse(
            id: "test-id",
            created: 0,
            model: request.model,
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("ok")),
                finishReason: "stop"
            )],
            usage: .init(promptTokens: 1, completionTokens: 1, totalTokens: 2)
        )
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        throw StubError.notImplemented
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw StubError.notImplemented
    }

    func streamChat(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        throw StubError.notImplemented
    }

    func streamNormalizedEvents(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
        throw StubError.notImplemented
    }

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        throw StubError.notImplemented
    }
}

private enum StubError: Error { case notImplemented }
