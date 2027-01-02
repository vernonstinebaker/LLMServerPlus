import Foundation
import LLMServerModels
import NIOCore
import NIOEmbedded
import NIOHTTP1
import Providers
@testable import ServerCore
import Testing

struct MetricsEndpointTests {
    @Test("GET /metrics returns Prometheus text, excludes remote models, and skips RequestLogStore")
    func metricsEndpointReturnsPrometheusAndSkipsLog() async throws {
        let localSnapshot = LocalMetricsSnapshot(
            processStartTimeSeconds: 1_700_000_000,
            queueStatus: QueueStatusSnapshot(queueDepth: 1, activeSlots: 1, queueCapacity: 8, slotCapacity: 2),
            prefixCache: PrefixCacheStats(prefixCacheHits: 4, prefixCacheMisses: 1),
            residentModels: [
                ResidentModelSnapshot(model: "local/model", state: .ready, weightsBytes: 2048, activeGenerations: 1),
                ResidentModelSnapshot(model: "local/loading", state: .loading, weightsBytes: 0, activeGenerations: 0)
            ],
            modelCounters: [
                ModelTokenCounters(
                    model: "local/model",
                    promptTokens: 50,
                    cachedPromptTokens: 20,
                    generationTokens: 30,
                    completedRequests: 2,
                    failedRequests: 0,
                    cancelledRequests: 0,
                    specDraftTokens: 0,
                    specAcceptedTokens: 0
                )
            ]
        )
        let router = ModelServiceRouter(
            localService: MetricsStubModelService(snapshot: localSnapshot),
            providers: ["remote": EmptyRemoteProvider()]
        )
        let logStore = RequestLogStore()
        let channel = try await makeChannel(modelService: router, logStore: logStore, processStartTime: 1_700_000_500)

        let response = try await send(channel: channel, method: .GET, uri: "/metrics")
        #expect(response.status == .ok)
        #expect(response.contentType == "text/plain; version=0.0.4; charset=utf-8")
        #expect(response.body.contains("llmserverplus_process_start_time_seconds 1700000500.000"))
        #expect(response.body.contains(#"llmserverplus_prompt_tokens_total{model="local/model"} 50"#))
        #expect(response.body.contains(#"llmserverplus_prompt_tokens_cached_total{model="local/model"} 20"#))
        #expect(response.body.contains(#"llmserverplus_model_loaded{model="local/model",state="ready"} 1"#))
        #expect(!response.body.contains("remote/"))
        #expect(await logStore.allEntries().isEmpty)
    }

    @Test("GET /health returns enriched payload with only ready resident models")
    func healthEndpointReturnsEnrichedPayload() async throws {
        let localSnapshot = LocalMetricsSnapshot(
            processStartTimeSeconds: 1_700_000_000,
            queueStatus: QueueStatusSnapshot(queueDepth: 2, activeSlots: 1, queueCapacity: 10, slotCapacity: 3),
            prefixCache: PrefixCacheStats(),
            residentModels: [
                ResidentModelSnapshot(model: "local/z-ready", state: .ready, weightsBytes: 100, activeGenerations: 0),
                ResidentModelSnapshot(model: "local/loading", state: .loading, weightsBytes: 0, activeGenerations: 0),
                ResidentModelSnapshot(model: "local/a-ready", state: .ready, weightsBytes: 200, activeGenerations: 1)
            ]
        )
        let logStore = RequestLogStore()
        let startTime = Date().timeIntervalSince1970 - 5
        let channel = try await makeChannel(
            modelService: MetricsStubModelService(snapshot: localSnapshot),
            logStore: logStore,
            processStartTime: startTime
        )

        let response = try await send(channel: channel, method: .GET, uri: "/health")
        #expect(response.status == .ok)
        #expect(response.contentType == "application/json")
        let decoded = try JSONCoding.decode(HealthResponse.self, from: Data(response.body.utf8))
        #expect(decoded.status == "healthy")
        #expect(decoded.name == "llmserverplus")
        #expect(!decoded.version.isEmpty)
        #expect(decoded.uptimeSeconds >= 4)
        #expect(decoded.loadedModels == ["local/a-ready", "local/z-ready"])
        #expect(decoded.activeSlots == 1)
        #expect(decoded.slotCapacity == 3)
        #expect(decoded.queueDepth == 2)
        #expect(decoded.queueCapacity == 10)
        #expect(await logStore.allEntries().isEmpty)
    }

    @Test("GET /metrics returns 401 when authToken is configured and request is unauthenticated")
    func metricsRequiresAuthWhenConfigured() async throws {
        let channel = try await makeChannel(
            modelService: MetricsStubModelService(snapshot: LocalMetricsSnapshot(
                processStartTimeSeconds: 0,
                queueStatus: QueueStatusSnapshot(queueDepth: 0, activeSlots: 0, queueCapacity: 0, slotCapacity: 0),
                prefixCache: PrefixCacheStats()
            )),
            config: ServerConfig(authToken: "secret", trustLoopback: false)
        )

        let unauth = try await send(channel: channel, method: .GET, uri: "/metrics")
        #expect(unauth.status == .unauthorized)

        let health = try await send(channel: channel, method: .GET, uri: "/health")
        #expect(health.status == .ok)
    }

    private func makeChannel(
        modelService: any ModelService,
        config: ServerConfig = ServerConfig(),
        logStore: RequestLogStore? = nil,
        processStartTime: Double = Date().timeIntervalSince1970
    ) async throws -> NIOAsyncTestingChannel {
        let loop = NIOAsyncTestingEventLoop()
        let channel = try await NIOAsyncTestingChannel(loop: loop) { channel in
            let deps = RequestHandlerDependencies(
                modelService: modelService,
                config: config,
                logStore: logStore,
                processStartTime: processStartTime
            )
            let handler = RequestHandler(dependencies: deps, eventLoop: loop)
            try channel.pipeline.syncOperations.addHandler(handler)
        }
        let addr = try SocketAddress(ipAddress: "127.0.0.1", port: 8080)
        try await loop.executeInContext {
            channel.connect(to: addr, promise: nil)
        }
        return channel
    }

    private func send(
        channel: NIOAsyncTestingChannel,
        method: HTTPMethod,
        uri: String,
        headers: HTTPHeaders = HTTPHeaders()
    ) async throws -> (status: HTTPResponseStatus, contentType: String?, body: String) {
        let head = HTTPRequestHead(version: .http1_1, method: method, uri: uri, headers: headers)
        try await channel.writeInbound(HTTPServerRequestPart.head(head))
        try await channel.writeInbound(HTTPServerRequestPart.end(nil))

        var status: HTTPResponseStatus = .internalServerError
        var contentType: String?
        var body = ""
        for _ in 0 ..< 50 {
            try await channel.testingEventLoop.run()
            if let part = try await channel.readOutbound(as: HTTPServerResponsePart.self) {
                switch part {
                case let .head(responseHead):
                    status = responseHead.status
                    contentType = responseHead.headers.first(name: "Content-Type")
                case let .body(ioData):
                    if case var .byteBuffer(buffer) = ioData {
                        body += buffer.readString(length: buffer.readableBytes) ?? ""
                    }
                case .end:
                    return (status, contentType, body)
                }
            } else {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        }
        return (status, contentType, body)
    }
}

private struct MetricsStubModelService: ModelService {
    let snapshot: LocalMetricsSnapshot

    func listModels() async -> [ModelInfo] {
        [ModelInfo(id: "local/catalog-only", name: "catalog-only", path: "/m", sizeBytes: 1)]
    }

    func completeChat(request _: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        throw NSError(domain: "Stub", code: 1)
    }

    func streamChat(
        request _: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw NSError(domain: "Stub", code: 1)
    }

    func residentModelsSnapshot() async -> [ResidentModelSnapshot] {
        snapshot.residentModels
    }

    func localMetricsSnapshot() async -> LocalMetricsSnapshot {
        snapshot
    }
}

private struct EmptyRemoteProvider: ProviderService {
    func listModels() async throws -> [ModelInfo] {
        [ModelInfo(id: "remote/secret-model", name: "secret-model", path: "", sizeBytes: 0)]
    }

    func completeChat(request _: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        throw NSError(domain: "Stub", code: 1)
    }

    func streamChat(
        request _: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw NSError(domain: "Stub", code: 1)
    }
}
