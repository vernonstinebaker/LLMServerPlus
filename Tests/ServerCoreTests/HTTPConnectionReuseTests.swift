import Foundation
import Inference
import LLMServerModels
import MCP
import NIOCore
import NIOEmbedded
import NIOHTTP1
@testable import ServerCore
import Testing

struct HTTPConnectionReuseTests {
    @Test("MCP server health on a reused connection observes live MCP service disable")
    func reusedConnectionObservesMCPDisable() async throws {
        let serverConfig = MCPServerConfig(name: "test-mcp", transport: .stdio, command: "echo")
        let config = ServerConfig(
            port: 8080,
            listenHost: "127.0.0.1",
            mcpEnabled: true,
            mcpServers: [serverConfig]
        )
        let box = MCPServiceBox(HealthStubMCPService())
        let channel = try await makeReuseChannel(
            config: config,
            mcpServiceProvider: { box.service }
        )
        try await sendReuseRequest(channel: channel, method: .GET, uri: "/mcp/servers/test-mcp/health")
        let first = try await readResponse(channel: channel)
        #expect(first.status == .ok)
        #expect(channel.isActive)

        box.update(nil)
        try await sendReuseRequest(channel: channel, method: .GET, uri: "/mcp/servers/test-mcp/health")
        let second = try await readResponse(channel: channel)
        #expect(second.status == .notFound)
        #expect(channel.isActive)
    }

    @Test("two ordinary JSON requests reuse an HTTP/1.1 connection")
    func twoJSONRequestsReuseConnection() async throws {
        let channel = try await makeReuseChannel()
        try await sendReuseRequest(channel: channel, method: .GET, uri: "/health")
        let first = try await readResponse(channel: channel)
        #expect(first.status == .ok)
        #expect(connectionToken(first.headers) == "keep-alive")
        #expect(channel.isActive)

        try await sendReuseRequest(channel: channel, method: .GET, uri: "/health")
        let second = try await readResponse(channel: channel)
        #expect(second.status == .ok)
        #expect(connectionToken(second.headers) == "keep-alive")
        #expect(channel.isActive)
        #expect(second.body.contains("healthy"))
    }

    @Test("pipelined JSON requests keep independent cancellation handles and respond in order")
    func pipelinedJSONRequestsRespondInOrder() async throws {
        let channel = try await makeReuseChannel()
        try await sendReuseRequest(channel: channel, method: .GET, uri: "/health")
        try await sendReuseRequest(channel: channel, method: .GET, uri: "/health")
        let first = try await readResponse(channel: channel)
        let second = try await readResponse(channel: channel)
        #expect(first.status == .ok)
        #expect(second.status == .ok)
        #expect(channel.isActive)
    }

    @Test("client Connection close is honored")
    func clientConnectionCloseHonored() async throws {
        let channel = try await makeReuseChannel()
        try await sendReuseRequest(
            channel: channel,
            method: .GET,
            uri: "/health",
            headers: [("Connection", "close")]
        )
        let response = try await readResponse(channel: channel)
        #expect(response.status == .ok)
        #expect(connectionToken(response.headers) == "close")
        try await waitUntilInactive(channel)
        #expect(!channel.isActive)
    }

    @Test("malformed request without a head closes the connection")
    func malformedRequestClosesConnection() async throws {
        let channel = try await makeReuseChannel()
        try await channel.writeInbound(HTTPServerRequestPart.end(nil))
        let response = try await readResponse(channel: channel)
        #expect(response.status == .badRequest)
        #expect(connectionToken(response.headers) == "close")
        try await waitUntilInactive(channel)
        #expect(!channel.isActive)
    }

    @Test("SSE completion closes after the stream")
    func sseCompletionClosesConnection() async throws {
        let channel = try await makeReuseChannel(modelService: FiniteStreamingModelService())
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))],
            stream: true
        ))
        try await sendReuseRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json"), ("Accept", "text/event-stream")],
            body: body
        )
        let head = try await readHead(channel: channel)
        #expect(head?.status == .ok)
        #expect(connectionToken(head?.headers ?? HTTPHeaders()) == "keep-alive")
        try await waitUntilInactive(channel, timeoutMs: 2000)
        #expect(!channel.isActive)
    }

    @Test("MCP JSON keeps the connection for a second request")
    func mcpJSONKeepsConnection() async throws {
        let channel = try await makeReuseChannel(
            config: ServerConfig(port: 8080, listenHost: "127.0.0.1", mcpEnabled: true)
        )
        try await sendReuseRequest(channel: channel, method: .GET, uri: "/mcp/status")
        let first = try await readResponse(channel: channel)
        #expect(first.status == .ok)
        #expect(connectionToken(first.headers) == "keep-alive")
        #expect(channel.isActive)

        try await sendReuseRequest(channel: channel, method: .GET, uri: "/health")
        let second = try await readResponse(channel: channel)
        #expect(second.status == .ok)
        #expect(channel.isActive)
    }

    @Test("MCP stream closes when the proxy stream finishes")
    func mcpStreamClosesAfterCompletion() async throws {
        let channel = try await makeReuseChannel(
            config: ServerConfig(port: 8080, listenHost: "127.0.0.1", mcpEnabled: true),
            mcpService: StreamingStubMCPService()
        )
        try await sendReuseRequest(
            channel: channel,
            method: .POST,
            uri: "/mcp",
            headers: [("Content-Type", "application/json")],
            body: Data(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#.utf8)
        )
        let head = try await readHead(channel: channel)
        #expect(head?.status == .ok)
        try await waitUntilInactive(channel, timeoutMs: 2000)
        #expect(!channel.isActive)
    }

    @Test("shutdown closes the connection")
    func shutdownClosesConnection() async throws {
        let channel = try await makeReuseChannel()
        try await sendReuseRequest(channel: channel, method: .POST, uri: "/v1/shutdown")
        let response = try await readResponse(channel: channel)
        #expect(response.status == .ok)
        #expect(connectionToken(response.headers) == "close")
        try await waitUntilInactive(channel)
        #expect(!channel.isActive)
    }

    @Test("channel close cancels a running request even if another is queued")
    func closeCancelsRunningAndDropsQueued() async throws {
        let modelService = SlowStreamingModelService()
        let channel = try await makeReuseChannel(modelService: modelService)
        let body = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: "test-model",
            messages: [.init(role: "user", content: .text("hi"))],
            stream: true
        ))
        try await sendReuseRequest(
            channel: channel,
            method: .POST,
            uri: "/v1/chat/completions",
            headers: [("Content-Type", "application/json")],
            body: body
        )
        try await sendReuseRequest(channel: channel, method: .GET, uri: "/health")
        try await Task.sleep(for: .milliseconds(80))
        #expect(await modelService.activeRequestCount == 1)

        try await channel.close().get()
        let deadline = ContinuousClock.now + .milliseconds(250)
        while ContinuousClock.now < deadline {
            if await modelService.activeRequestCount == 0 {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await modelService.activeRequestCount == 0)
    }
}

private struct CapturedHTTPResponse {
    var status: HTTPResponseStatus?
    var headers = HTTPHeaders()
    var body = ""
}

private func connectionToken(_ headers: HTTPHeaders) -> String? {
    headers.first(name: "connection")?.lowercased()
}

private func makeReuseChannel(
    modelService: (any ModelService)? = nil,
    config: ServerConfig? = nil,
    mcpService: (any MCPService)? = nil,
    mcpServiceProvider: (@Sendable () -> (any MCPService)?)? = nil
) async throws -> NIOAsyncTestingChannel {
    let loop = NIOAsyncTestingEventLoop()
    let effectiveConfig = config ?? ServerConfig(port: 8080, listenHost: "127.0.0.1")
    let channel = try await NIOAsyncTestingChannel(loop: loop) { channel in
        let handler = RequestHandler(
            modelService: modelService ?? StubReuseModelService(),
            config: effectiveConfig,
            eventLoop: loop,
            mcpService: mcpService,
            mcpServiceProvider: mcpServiceProvider
        )
        try channel.pipeline.syncOperations.addHandler(handler)
    }
    let addr = try SocketAddress(ipAddress: "127.0.0.1", port: 8080)
    try await loop.executeInContext {
        channel.connect(to: addr, promise: nil)
    }
    return channel
}

private func sendReuseRequest(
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

private func readHead(
    channel: NIOAsyncTestingChannel,
    timeoutMs: Int = 1000
) async throws -> HTTPResponseHead? {
    let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
    while ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
        if let part = try await channel.readOutbound(as: HTTPServerResponsePart.self) {
            if case let .head(head) = part {
                return head
            }
        }
    }
    return nil
}

private func readResponse(
    channel: NIOAsyncTestingChannel,
    timeoutMs: Int = 1000
) async throws -> CapturedHTTPResponse {
    var captured = CapturedHTTPResponse()
    let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
    while ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
        while let part = try await channel.readOutbound(as: HTTPServerResponsePart.self) {
            switch part {
            case let .head(head):
                captured.status = head.status
                captured.headers = head.headers
            case let .body(body):
                if case var .byteBuffer(buf) = body {
                    captured.body += buf.readString(length: buf.readableBytes) ?? ""
                }
            case .end:
                return captured
            }
        }
    }
    return captured
}

private func waitUntilInactive(_ channel: NIOAsyncTestingChannel, timeoutMs: Int = 1000) async throws {
    let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
    while ContinuousClock.now < deadline {
        if !channel.isActive {
            return
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

private actor StubReuseModelService: ModelService {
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
        OpenAIModels.ChatCompletionResponse(
            id: "reuse",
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
        try await completeChat(request: request, priority: .normal)
    }

    func streamChat(request _: OpenAIModels.ChatCompletionRequest, priority _: RequestPriority) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        throw StubReuseError.notImplemented
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        try await streamChat(request: request, priority: .normal)
    }

    func streamNormalizedEvents(
        request _: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        throw StubReuseError.notImplemented
    }

    func streamNormalizedEvents(request: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
        try await streamNormalizedEvents(request: request, priority: .normal)
    }
}

private enum StubReuseError: Error { case notImplemented }

private actor FiniteStreamingModelService: ModelService {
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

    func completeChat(request _: OpenAIModels.ChatCompletionRequest, priority _: RequestPriority) async throws
        -> OpenAIModels.ChatCompletionResponse
    {
        throw StubReuseError.notImplemented
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        try await completeChat(request: request, priority: .normal)
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in
            let chunk = OpenAIModels.ChatCompletionChunk(
                id: "chunk",
                created: 0,
                model: request.model,
                choices: [.init(index: 0, delta: .init(role: "assistant", content: "hi"), finishReason: "stop")]
            )
            continuation.yield(chunk)
            continuation.finish()
        }
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        try await streamChat(request: request, priority: .normal)
    }

    func streamNormalizedEvents(
        request _: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        throw StubReuseError.notImplemented
    }

    func streamNormalizedEvents(request: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
        try await streamNormalizedEvents(request: request, priority: .normal)
    }
}

private actor HealthStubMCPService: MCPService {
    func startProxyServer() async throws {}
    func stopProxyServer() async {}

    func handleProxyRequest(
        method _: String,
        path _: String,
        headers _: [String: String],
        body _: Data?
    ) async -> HTTPResponse? {
        nil
    }

    func status() async throws -> MCPStatusResponse {
        MCPStatusResponse(servers: [
            MCPServerSummary(id: UUID(), name: "test-mcp", connected: true, toolCount: 0)
        ])
    }

    func serverStatus(name: String) async -> MCPServerSummary? {
        MCPServerSummary(id: UUID(), name: name, connected: true, toolCount: 0)
    }

    func listTools() async throws -> MCPToolsResponse {
        MCPToolsResponse(servers: [], tools: [])
    }

    func listToolsForServer(_: String) async throws -> MCPServerSummary {
        throw MCPServiceError.invalidConfiguration("stub")
    }

    func searchTools(query: String, limit _: Int, server _: String?) async throws -> MCPToolSearchResponse {
        MCPToolSearchResponse(query: query, results: [])
    }

    func callTool(name _: String, arguments _: JSONValue?) async throws -> MCPCallResponse {
        MCPCallResponse(content: [], isError: false)
    }
}

private actor StreamingStubMCPService: MCPService {
    func startProxyServer() async throws {}
    func stopProxyServer() async {}

    func handleProxyRequest(
        method _: String,
        path _: String,
        headers _: [String: String],
        body _: Data?
    ) async -> HTTPResponse? {
        let stream = AsyncThrowingStream<Data, Error> { continuation in
            continuation.yield(Data("data: ok\n\n".utf8))
            continuation.finish()
        }
        return .stream(stream, headers: [:])
    }

    func status() async throws -> MCPStatusResponse {
        MCPStatusResponse(servers: [])
    }

    func serverStatus(name _: String) async -> MCPServerSummary? {
        nil
    }

    func listTools() async throws -> MCPToolsResponse {
        MCPToolsResponse(servers: [], tools: [])
    }

    func listToolsForServer(_: String) async throws -> MCPServerSummary {
        throw MCPServiceError.invalidConfiguration("stub")
    }

    func searchTools(query: String, limit _: Int, server _: String?) async throws -> MCPToolSearchResponse {
        MCPToolSearchResponse(query: query, results: [])
    }

    func callTool(name _: String, arguments _: JSONValue?) async throws -> MCPCallResponse {
        MCPCallResponse(content: [], isError: false)
    }
}

private actor SlowStreamingModelService: ModelService {
    private(set) var activeRequestCount = 0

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
        activeRequestCount
    }

    func completeChat(request _: OpenAIModels.ChatCompletionRequest, priority _: RequestPriority) async throws
        -> OpenAIModels.ChatCompletionResponse
    {
        throw StubReuseError.notImplemented
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        try await completeChat(request: request, priority: .normal)
    }

    func streamChat(
        request _: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in
            Task {
                await self.startStream(continuation: continuation)
            }
        }
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        try await streamChat(request: request, priority: .normal)
    }

    func streamNormalizedEvents(
        request _: OpenAIModels.ChatCompletionRequest,
        priority _: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        throw StubReuseError.notImplemented
    }

    func streamNormalizedEvents(request: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
        try await streamNormalizedEvents(request: request, priority: .normal)
    }

    private func startStream(
        continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation
    ) async {
        activeRequestCount += 1
        continuation.onTermination = { @Sendable _ in
            Task { await self.endStream() }
        }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func endStream() {
        activeRequestCount = max(0, activeRequestCount - 1)
    }
}
