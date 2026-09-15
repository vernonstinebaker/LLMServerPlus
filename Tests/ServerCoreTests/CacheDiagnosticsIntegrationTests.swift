import Foundation
@testable import Inference
import LLMServerModels
import NIOCore
import NIOEmbedded
import NIOHTTP1
@testable import ServerCore
import Testing

struct CacheDiagnosticsIntegrationTests {
    @Test("GET /v1/diagnostics/cache reports non-zero prefix hits after stable prefix reuse")
    func diagnosticsCacheReportsPrefixHits() async throws {
        let modelService = InstrumentedModelService()
        await modelService.seedStablePrefixHit()

        let channel = try await makeDiagnosticsChannel(modelService: modelService)
        try await sendDiagnosticsRequest(channel: channel, method: .GET, uri: "/v1/diagnostics/cache")
        let cacheResponse = try await readDiagnosticsResponse(channel: channel)

        #expect(cacheResponse.status == .ok)
        let stats = try JSONCoding.decode(PrefixCacheStats.self, from: Data(cacheResponse.body.utf8))
        #expect(stats.prefixCacheHits > 0)
        #expect(stats.availability == .authoritative)
    }
}

private actor InstrumentedModelService: ModelService {
    private var tracker = PrefixCacheTracker()

    func seedStablePrefixHit() {
        let cacheHint = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "shared system prompt",
            toolNames: [],
            prefixTokens: [],
            policy: PrefixCachePolicy()
        )
        _ = tracker.recordLookup(modelName: "bench-model", sessionId: "turn-1", cacheHint: cacheHint)
        tracker.commit(
            modelName: "bench-model",
            sessionId: "turn-1",
            cacheHint: cacheHint,
            maxPrefixCachesPerModel: 2
        )
        _ = tracker.recordLookup(modelName: "bench-model", sessionId: "turn-2", cacheHint: cacheHint)
    }

    func listModels() async -> [ModelInfo] {
        []
    }

    func createEmbeddings(
        request: OpenAIModels.EmbeddingRequest,
        priority _: RequestPriority
    ) async throws -> OpenAIModels.EmbeddingResponse {
        OpenAIModels.EmbeddingResponse(
            data: [],
            model: request.model,
            usage: .init(promptTokens: 0, completionTokens: 0, totalTokens: 0)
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
        priority _: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        let cacheHint = PrefixCacheKeyBuilder.cacheKey(
            systemContent: request.messages.first(where: { $0.role == "system" })?.textContent ?? "",
            toolNames: [],
            prefixTokens: [],
            policy: PrefixCachePolicy()
        )
        _ = tracker.recordLookup(
            modelName: request.model,
            sessionId: request.sessionId,
            cacheHint: cacheHint
        )
        tracker.commit(
            modelName: request.model,
            sessionId: request.sessionId,
            cacheHint: cacheHint,
            maxPrefixCachesPerModel: 2
        )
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

    func completeChat(request _: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        throw InstrumentedServiceError.notImplemented
    }

    func streamChat(request _: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<
        OpenAIModels.ChatCompletionChunk,
        Error
    > {
        throw InstrumentedServiceError.notImplemented
    }

    func streamChat(
        request _: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw InstrumentedServiceError.notImplemented
    }

    func streamNormalizedEvents(request _: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<
        NormalizedStreamEvent,
        Error
    > {
        throw InstrumentedServiceError.notImplemented
    }

    func streamNormalizedEvents(
        request _: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        throw InstrumentedServiceError.notImplemented
    }

    func prefixCacheStats() async -> PrefixCacheStats {
        tracker.makeStats(invalidations: 0)
    }
}

private enum InstrumentedServiceError: Error { case notImplemented }

private func makeDiagnosticsChannel(modelService: any ModelService) async throws -> NIOAsyncTestingChannel {
    let loop = NIOAsyncTestingEventLoop()
    let config = ServerConfig(port: 8080, listenHost: "127.0.0.1")
    let channel = try await NIOAsyncTestingChannel(loop: loop) { channel in
        let handler = RequestHandler(
            modelService: modelService,
            config: config,
            eventLoop: loop,
            mcpService: nil
        )
        try channel.pipeline.syncOperations.addHandler(handler)
    }
    let addr = try SocketAddress(ipAddress: "127.0.0.1", port: 8080)
    try await loop.executeInContext {
        channel.connect(to: addr, promise: nil)
    }
    return channel
}

private struct DiagnosticsHTTPResponse {
    let status: HTTPResponseStatus
    let body: String
}

private func readDiagnosticsResponse(
    channel: NIOAsyncTestingChannel,
    timeoutMs: Int = 2000
) async throws -> DiagnosticsHTTPResponse {
    var status: HTTPResponseStatus?
    var body = ""
    let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
    while ContinuousClock.now < deadline {
        try await Task.sleep(nanoseconds: 5_000_000)
        while let part = try await channel.readOutbound(as: HTTPServerResponsePart.self) {
            switch part {
            case let .head(head):
                status = head.status
            case let .body(buffer):
                if case var .byteBuffer(buf) = buffer {
                    body += buf.readString(length: buf.readableBytes) ?? ""
                }
            case .end:
                return DiagnosticsHTTPResponse(status: status ?? .internalServerError, body: body)
            }
        }
    }
    return DiagnosticsHTTPResponse(status: status ?? .internalServerError, body: body)
}

private func sendDiagnosticsRequest(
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
