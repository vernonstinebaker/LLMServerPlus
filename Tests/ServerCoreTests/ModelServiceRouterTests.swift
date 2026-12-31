import Foundation
import LLMServerModels
import NIOHTTP1
import Providers
@testable import ServerCore
import Testing

struct ModelServiceRouterTests {
    @Test("listModels merges local and remote models")
    func listModelsMergesSources() async {
        let local = TestModelService(models: [ModelInfo(
            id: "local/model",
            name: "model",
            path: "/tmp/model",
            sizeBytes: 1
        )])
        let remote = TestProviderService(models: [ModelInfo(
            id: "openai/gpt-4o",
            name: "gpt-4o",
            path: "",
            sizeBytes: 0
        )])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        let models = await router.listModels()

        #expect(models.map(\.id) == ["local/model", "openai/gpt-4o"])
    }

    @Test("listModels coalesces concurrent remote provider listing")
    func listModelsCoalescesConcurrentRemoteListing() async {
        let local = TestModelService(models: [])
        let remote = CountingProviderService(models: [ModelInfo(
            id: "openai/gpt-4o",
            name: "gpt-4o",
            path: "",
            sizeBytes: 0
        )])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        async let first = router.listModels()
        async let second = router.listModels()
        let models = await first + second

        #expect(models.count { $0.id == "openai/gpt-4o" } == 2)
        #expect(await remote.listCallCount == 1)
    }

    @Test("listModels returns cached remote models after refresh failure")
    func listModelsReturnsCachedRemoteModelsAfterRefreshFailure() async {
        let remote = CountingProviderService(models: [ModelInfo(
            id: "openai/gpt-4o",
            name: "gpt-4o",
            path: "",
            sizeBytes: 0
        )])
        let cache = RemoteModelListCache(ttl: 0)

        let initial = await cache.models(providerName: "openai", provider: remote)
        await remote.setShouldFail(true)
        let cached = await cache.models(providerName: "openai", provider: remote)

        #expect(initial.map(\.id) == ["openai/gpt-4o"])
        #expect(cached.map(\.id) == ["openai/gpt-4o"])
        #expect(await remote.listCallCount == 2)
    }

    @Test("listModels uses cached remote models while cache is fresh")
    func listModelsUsesFreshRemoteCache() async {
        let local = TestModelService(models: [])
        let remote = CountingProviderService(models: [ModelInfo(
            id: "openai/gpt-4o",
            name: "gpt-4o",
            path: "",
            sizeBytes: 0
        )])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        _ = await router.listModels()
        _ = await router.listModels()

        #expect(await remote.listCallCount == 1)
    }

    @Test("aggregatedModelCount uses cached provider counts without refetch")
    func aggregatedModelCountUsesCacheWithoutRefetch() async {
        let remote = CountingProviderService(models: [ModelInfo(
            id: "openai/gpt-4o",
            name: "gpt-4o",
            path: "",
            sizeBytes: 0
        )])
        let cache = RemoteModelListCache(ttl: 300)

        _ = await cache.models(providerName: "openai", provider: remote)
        let firstCount = await cache.aggregatedModelCount(providers: ["openai": remote])
        let secondCount = await cache.aggregatedModelCount(providers: ["openai": remote])

        #expect(firstCount == 1)
        #expect(secondCount == 1)
        #expect(await remote.listCallCount == 1)
    }

    @Test("completeChat routes provider models and strips prefix")
    func completeChatRoutesProvider() async throws {
        let local = TestModelService(models: [])
        let remote = TestProviderService(models: [])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        _ = try await router.completeChat(request: .init(
            model: "openai/gpt-4o",
            messages: [.init(role: "user", content: .text("Hello"))]
        ))

        let received = await remote.lastCompletedRequest
        #expect(received?.model == "gpt-4o")
    }

    @Test("Provider-bound chat carries the conversation id Command Code requires")
    func providerChatCarriesCommandCodeSession() async {
        let capture = UpstreamRequestCapture()
        let provider = OpenAIProvider(
            baseURL: "https://api.commandcode.ai/provider/v1",
            apiKey: "k",
            name: "Command Code",
            transport: UpstreamCaptureTransport(capture: capture)
        )
        let router = ModelServiceRouter(
            localService: TestModelService(models: []),
            providers: ["Command Code": provider]
        )
        let inbound = ConversationSessionHeader.resolve(
            HTTPHeaders([
                ("content-type", "application/json"),
                ("x-claude-code-session-id", "ses_agent")
            ])
        )

        _ = await OpenAIHandler(modelService: router).handleChatCompletionWithHeaders(
            body: Data(#"{"model":"Command Code/deepseek-v4-flash","messages":[{"role":"user","content":"hi"}]}"#.utf8),
            forwardedSessionID: inbound
        )
        _ = await AnthropicHandler(modelService: router).handleMessages(
            body: Data(
                #"{"model":"Command Code/deepseek-v4-flash","max_tokens":16,"messages":[{"role":"user","content":"hi"}]}"#
                    .utf8
            ),
            forwardedSessionID: inbound
        )

        let requests = await capture.requests
        #expect(requests.count == 2)
        for request in requests {
            #expect(request.url?.path.hasSuffix("/chat/completions") == true)
            #expect(request.value(forHTTPHeaderField: "CommandCode-Session-Id") == "ses_agent")
        }
    }

    @Test("completeChat keeps local model IDs unchanged")
    func completeChatUsesLocalService() async throws {
        let local = TestModelService(models: [])
        let remote = TestProviderService(models: [])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        _ = try await router.completeChat(request: .init(
            model: "mlx-community/test-model",
            messages: [.init(role: "user", content: .text("Hello"))]
        ))

        let localRequest = await local.lastCompletedRequest
        let remoteRequest = await remote.lastCompletedRequest
        #expect(localRequest?.model == "mlx-community/test-model")
        #expect(remoteRequest == nil)
    }

    @Test("upstreamRequest propagates includeReasoning to provider via completeChat")
    func upstreamRequestPropagatesIncludeReasoning() async throws {
        let local = TestModelService(models: [])
        let remote = TestProviderService(models: [])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        _ = try await router.completeChat(request: .init(
            model: "openai/gpt-4o",
            messages: [.init(role: "user", content: .text("Hello"))],
            includeReasoning: true
        ))

        let received = await remote.lastCompletedRequest
        #expect(received?.model == "gpt-4o")
        #expect(received?.includeReasoning == true)
    }

    @Test("upstreamRequest propagates includeReasoning to provider via streamChat")
    func upstreamRequestPropagatesIncludeReasoningStream() async throws {
        let local = TestModelService(models: [])
        let remote = TestProviderService(models: [])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        let stream = try await router.streamChat(request: .init(
            model: "openai/gpt-4o",
            messages: [.init(role: "user", content: .text("Hello"))],
            includeReasoning: true
        ))
        for try await _ in stream {}

        let received = await remote.lastStreamChatRequest
        #expect(received?.model == "gpt-4o")
        #expect(received?.includeReasoning == true)
    }

    @Test("streamNormalizedEvents routes provider models and strips prefix")
    func streamNormalizedEventsRoutesProvider() async throws {
        let local = TestModelService(models: [])
        let remote = TestProviderService(models: [])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        let stream = try await router.streamNormalizedEvents(request: .init(
            model: "openai/gpt-4o",
            messages: [.init(role: "user", content: .text("Hello"))],
            includeReasoning: true
        ))
        for try await _ in stream {}

        let received = await remote.lastStreamNormalizedRequest
        #expect(received?.model == "gpt-4o")
        #expect(received?.includeReasoning == true)
    }

    @Test("queueDepth() delegates to local service")
    func queueDepthDelegatesToLocalService() async {
        let local = TestModelService(models: [], queueDepth: 5)
        let router = ModelServiceRouter(localService: local, providers: [:])
        let depth = await router.queueDepth()
        #expect(depth == 5)
    }

    @Test("activeSlotCount() delegates to local service")
    func activeSlotCountDelegatesToLocalService() async {
        let local = TestModelService(models: [], activeSlotCount: 2)
        let router = ModelServiceRouter(localService: local, providers: [:])
        let count = await router.activeSlotCount()
        #expect(count == 2)
    }

    @Test("queueDepth() returns zero for provider-routed request via protocol default")
    func queueDepthForProviderIsZero() async {
        let local = TestModelService(models: [], queueDepth: 0)
        let remote = TestProviderService(models: [])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])
        let depth = await router.queueDepth()
        #expect(depth == 0)
    }

    @Test("queueCapacity() delegates to local service")
    func queueCapacityDelegatesToLocalService() async {
        let local = TestModelService(models: [], queueCapacity: 10)
        let router = ModelServiceRouter(localService: local, providers: [:])
        let capacity = await router.queueCapacity()
        #expect(capacity == 10)
    }

    @Test("slotCapacity() delegates to local service")
    func slotCapacityDelegatesToLocalService() async {
        let local = TestModelService(models: [], slotCapacity: 3)
        let router = ModelServiceRouter(localService: local, providers: [:])
        let capacity = await router.slotCapacity()
        #expect(capacity == 3)
    }

    @Test("queueStatusSnapshot() delegates to local service")
    func queueStatusSnapshotDelegatesToLocalService() async {
        let snapshot = QueueStatusSnapshot(queueDepth: 2, activeSlots: 1, queueCapacity: 10, slotCapacity: 3)
        let local = TestModelService(models: [], queueStatusSnapshot: snapshot)
        let router = ModelServiceRouter(localService: local, providers: [:])
        let result = await router.queueStatusSnapshot()
        #expect(result == snapshot)
    }

    @Test("prefixCacheStats() delegates to local service")
    func prefixCacheStatsDelegatesToLocalService() async {
        let stats = PrefixCacheStats(hits: 4, misses: 1, warmups: 2, invalidations: 0)
        let local = TestModelService(models: [], prefixCacheStats: stats)
        let router = ModelServiceRouter(localService: local, providers: [:])
        let result = await router.prefixCacheStats()
        #expect(result == stats)
    }

    @Test("createEmbeddings() delegates to local service and preserves priority")
    func createEmbeddingsDelegatesToLocalService() async throws {
        let local = TestModelService(models: [])
        let router = ModelServiceRouter(localService: local, providers: [:])

        let response = try await router.createEmbeddings(
            request: .init(model: "mlx-community/embed-model", input: .multiple(["a", "b"])),
            priority: .high
        )

        let request = await local.lastEmbeddingRequest
        let priority = await local.lastEmbeddingPriority
        #expect(request?.model == "mlx-community/embed-model")
        #expect(request?.input.values == ["a", "b"])
        #expect(priority == .high)
        #expect(response.data.count == 2)
    }

    @Test("distributedInferenceDiagnostics() delegates to local service")
    func distributedInferenceDiagnosticsDelegatesToLocalService() async {
        let diagnostics = DistributedInferenceDiagnostics(
            configuredMode: .replica,
            effectiveMode: "evaluation-only",
            discoveryEnabled: true,
            staticPeerCount: 2,
            trustMode: .allowlist,
            jacclAvailable: true,
            anyDistributedBackendAvailable: true,
            executionReady: false,
            recommendedAction: "evaluate",
            notes: ["note"]
        )
        let local = TestModelService(models: [], distributedDiagnostics: diagnostics)
        let router = ModelServiceRouter(localService: local, providers: [:])
        let result = await router.distributedInferenceDiagnostics()
        #expect(result == diagnostics)
    }

    @Test("router forwards every control losslessly except the provider prefix")
    func routerForwardsControlsLosslessly() async throws {
        let remote = TestProviderService(models: [])
        let local = TestModelService(models: [])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])
        let request = OpenAIModels.ChatCompletionRequest(
            model: "openai/gpt-4o",
            messages: [.init(role: "user", content: .text("hi"))],
            sessionId: "s-1",
            maxTokens: 128,
            temperature: 0.4,
            topP: 0.8,
            topK: 30,
            minP: 0.02,
            stream: true,
            stop: ["END"],
            tools: [.init(function: .init(name: "f"))],
            toolChoice: .auto,
            responseFormat: .init(type: "json_object"),
            includeReasoning: true,
            repetitionPenalty: 1.05,
            presencePenalty: 0.1,
            frequencyPenalty: 0.2,
            draftModel: "d",
            numDraftTokens: 3,
            draftStrategy: "mtp",
            drafterPath: "/d",
            blockSize: 2,
            branchingBudget: 6,
            logprobs: true,
            topLogprobs: 2,
            thinkingBudget: 64,
            reasoningEffort: "low"
        )

        _ = try await router.completeChat(request: request)

        let forwarded = try #require(await remote.lastCompletedRequest)
        #expect(forwarded.model == "gpt-4o", "only the provider prefix may be removed")
        #expect(forwarded.sessionId == "s-1")
        #expect(forwarded.maxTokens == 128)
        #expect(forwarded.temperature == 0.4)
        #expect(forwarded.topP == 0.8)
        #expect(forwarded.topK == 30)
        #expect(forwarded.minP == 0.02)
        #expect(forwarded.stop == ["END"])
        #expect(forwarded.tools?.first?.function.name == "f")
        #expect(forwarded.responseFormat?.type == "json_object")
        #expect(forwarded.includeReasoning == true)
        #expect(forwarded.repetitionPenalty == 1.05)
        #expect(forwarded.presencePenalty == 0.1)
        #expect(forwarded.frequencyPenalty == 0.2)
        #expect(forwarded.draftModel == "d")
        #expect(forwarded.numDraftTokens == 3)
        #expect(forwarded.draftStrategy == "mtp")
        #expect(forwarded.drafterPath == "/d")
        #expect(forwarded.blockSize == 2)
        #expect(forwarded.branchingBudget == 6)
        #expect(forwarded.logprobs == true)
        #expect(forwarded.topLogprobs == 2)
        #expect(forwarded.thinkingBudget == 64)
        #expect(forwarded.reasoningEffort == "low")
    }

    @Test("remote-provider embeddings return a structured capability error")
    func remoteEmbeddingsReturnCapabilityError() async throws {
        let remote = TestProviderService(models: [])
        let local = TestModelService(models: [])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])
        let handler = OpenAIHandler(modelService: router)
        let body = try JSONCoding.encode(OpenAIModels.EmbeddingRequest(
            model: "openai/text-embed",
            input: .single("hello")
        ))

        let (status, json, _) = await handler.handleEmbeddings(body: body)

        #expect(status.code == 400, "capability gaps must be client-facing 4xx, not opaque 5xx")
        #expect(json.contains("embeddings"))
    }

    @Test("completeChat(request:priority:) forwards priority to local service")
    func completeChatForwardsPriorityToLocalService() async throws {
        let local = TestModelService(models: [])
        let router = ModelServiceRouter(localService: local, providers: [:])

        _ = try await router.completeChat(
            request: .init(model: "mlx-community/test-model", messages: [.init(role: "user", content: .text("hi"))]),
            priority: .high
        )

        #expect(await local.lastCompletedPriority == .high)
        #expect(await local.lastCompletedRequest?.model == "mlx-community/test-model")
    }

    @Test("streamChat(request:priority:) forwards priority to local service")
    func streamChatForwardsPriorityToLocalService() async throws {
        let local = TestModelService(models: [])
        let router = ModelServiceRouter(localService: local, providers: [:])

        let stream = try await router.streamChat(
            request: .init(model: "mlx-community/test-model", messages: [.init(role: "user", content: .text("hi"))]),
            priority: .low
        )
        for try await _ in stream {}

        #expect(await local.lastStreamChatPriority == .low)
        #expect(await local.lastStreamChatRequest?.model == "mlx-community/test-model")
    }

    @Test("streamNormalizedEvents(request:priority:) forwards priority to local service")
    func streamNormalizedEventsForwardsPriorityToLocalService() async throws {
        let local = TestModelService(models: [])
        let router = ModelServiceRouter(localService: local, providers: [:])

        let stream = try await router.streamNormalizedEvents(
            request: .init(model: "mlx-community/test-model", messages: [.init(role: "user", content: .text("hi"))]),
            priority: .high
        )
        for try await _ in stream {}

        #expect(await local.lastStreamNormalizedPriority == .high)
        #expect(await local.lastStreamNormalizedRequest?.model == "mlx-community/test-model")
    }

    @Test("localMemoryDiagnostics() delegates to local service")
    func localMemoryDiagnosticsDelegatesToLocalService() async {
        let diagnostics = MemoryDiagnostics(
            physicalMemoryBytes: 64 * 1024 * 1024 * 1024,
            mlxMemoryCacheLimitBytes: 1024,
            appliedWiredLimitMB: 8192,
            limitation: "test-limit"
        )
        let local = TestModelService(models: [], memoryDiagnostics: diagnostics)
        let remote = TestProviderService(models: [])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        let result = await router.localMemoryDiagnostics()
        #expect(result == diagnostics)
    }

    @Test("latestBenchmarkDiagnostics() delegates to local service")
    func latestBenchmarkDiagnosticsDelegatesToLocalService() async {
        let diagnostics = BenchmarkDiagnostics(status: .unavailable, message: "test-unavailable")
        let local = TestModelService(models: [], benchmarkDiagnostics: diagnostics)
        let remote = TestProviderService(models: [])
        let router = ModelServiceRouter(localService: local, providers: ["openai": remote])

        let result = await router.latestBenchmarkDiagnostics()
        #expect(result == diagnostics)
    }
}

private actor TestModelService: ModelService {
    let models: [ModelInfo]
    var lastCompletedRequest: OpenAIModels.ChatCompletionRequest?
    var lastCompletedPriority: RequestPriority?
    var lastStreamChatRequest: OpenAIModels.ChatCompletionRequest?
    var lastStreamChatPriority: RequestPriority?
    var lastStreamNormalizedRequest: OpenAIModels.ChatCompletionRequest?
    var lastStreamNormalizedPriority: RequestPriority?
    var lastEmbeddingRequest: OpenAIModels.EmbeddingRequest?
    var lastEmbeddingPriority: RequestPriority?
    private let queueStatusSnapshotValue: QueueStatusSnapshot
    private let prefixCacheStatsValue: PrefixCacheStats
    private let memoryDiagnosticsValue: MemoryDiagnostics
    private let benchmarkDiagnosticsValue: BenchmarkDiagnostics
    private let distributedDiagnosticsValue: DistributedInferenceDiagnostics

    init(
        models: [ModelInfo],
        queueDepth: Int = 0,
        activeSlotCount: Int = 0,
        queueCapacity: Int = 0,
        slotCapacity: Int = 0,
        queueStatusSnapshot: QueueStatusSnapshot? = nil,
        prefixCacheStats: PrefixCacheStats = PrefixCacheStats(),
        memoryDiagnostics: MemoryDiagnostics = MemoryDiagnostics(
            physicalMemoryBytes: 0,
            mlxMemoryCacheLimitBytes: nil,
            appliedWiredLimitMB: nil
        ),
        benchmarkDiagnostics: BenchmarkDiagnostics = .noResult,
        distributedDiagnostics: DistributedInferenceDiagnostics? = nil
    ) {
        self.models = models
        queueStatusSnapshotValue = queueStatusSnapshot
            ?? QueueStatusSnapshot(
                queueDepth: queueDepth,
                activeSlots: activeSlotCount,
                queueCapacity: queueCapacity,
                slotCapacity: slotCapacity
            )
        prefixCacheStatsValue = prefixCacheStats
        memoryDiagnosticsValue = memoryDiagnostics
        benchmarkDiagnosticsValue = benchmarkDiagnostics
        distributedDiagnosticsValue = distributedDiagnostics
            ?? DistributedInferenceDiagnostics(
                configuredMode: .off,
                effectiveMode: "local-only",
                discoveryEnabled: false,
                staticPeerCount: 0,
                trustMode: .tofu,
                jacclAvailable: false,
                anyDistributedBackendAvailable: false,
                executionReady: false,
                recommendedAction: "disabled",
                notes: []
            )
    }

    func listModels() async -> [ModelInfo] {
        models
    }

    func queueStatusSnapshot() async -> QueueStatusSnapshot {
        queueStatusSnapshotValue
    }

    func prefixCacheStats() async -> PrefixCacheStats {
        prefixCacheStatsValue
    }

    func localMemoryDiagnostics() async -> MemoryDiagnostics {
        memoryDiagnosticsValue
    }

    func latestBenchmarkDiagnostics() async -> BenchmarkDiagnostics {
        benchmarkDiagnosticsValue
    }

    func distributedInferenceDiagnostics() async -> DistributedInferenceDiagnostics {
        distributedDiagnosticsValue
    }

    func createEmbeddings(
        request: OpenAIModels.EmbeddingRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.EmbeddingResponse {
        lastEmbeddingRequest = request
        lastEmbeddingPriority = priority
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

    func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        lastCompletedRequest = request
        lastCompletedPriority = priority
        return OpenAIModels.ChatCompletionResponse(
            id: "local-response",
            created: 0,
            model: request.model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: .init(role: "assistant", content: .text("ok")),
                finishReason: "stop"
            )]
        )
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        try await completeChat(request: request, priority: .normal)
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        lastStreamChatRequest = request
        lastStreamChatPriority = priority
        return AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }

    func streamChat(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request, priority: .normal)
    }

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        lastStreamNormalizedRequest = request
        lastStreamNormalizedPriority = priority
        return AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }

    func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        try await streamNormalizedEvents(request: request, priority: .normal)
    }
}

private actor TestProviderService: ProviderService {
    let models: [ModelInfo]
    var lastCompletedRequest: OpenAIModels.ChatCompletionRequest?
    var lastStreamChatRequest: OpenAIModels.ChatCompletionRequest?
    var lastStreamNormalizedRequest: OpenAIModels.ChatCompletionRequest?

    init(models: [ModelInfo]) {
        self.models = models
    }

    func listModels() async throws -> [ModelInfo] {
        models
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        lastCompletedRequest = request
        return OpenAIModels.ChatCompletionResponse(
            id: "provider-response",
            created: 0,
            model: request.model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: .init(role: "assistant", content: .text("ok")),
                finishReason: "stop"
            )]
        )
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        lastStreamChatRequest = request
        return AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }

    func streamNormalizedEvents(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        lastStreamNormalizedRequest = request
        return AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }
}

private actor CountingProviderService: ProviderService {
    private let models: [ModelInfo]
    private(set) var listCallCount = 0
    private var shouldFail = false

    init(models: [ModelInfo]) {
        self.models = models
    }

    func setShouldFail(_ value: Bool) {
        shouldFail = value
    }

    func listModels() async throws -> [ModelInfo] {
        listCallCount += 1
        try await Task.sleep(for: .milliseconds(50))
        if shouldFail {
            throw ProviderError.requestFailed("model list failed")
        }
        return models
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "provider-response",
            created: 0,
            model: request.model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: .init(role: "assistant", content: .text("ok")),
                finishReason: "stop"
            )]
        )
    }

    func streamChat(
        request _: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }
}

private actor UpstreamRequestCapture {
    private(set) var requests: [URLRequest] = []

    func record(_ request: URLRequest) {
        requests.append(request)
    }
}

private struct UpstreamCaptureTransport: HTTPTransport {
    let capture: UpstreamRequestCapture

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        await capture.record(request)
        throw URLError(.badServerResponse)
    }

    func byteStream(for request: URLRequest) async throws -> (AsyncThrowingStream<Data, Error>, URLResponse) {
        await capture.record(request)
        throw URLError(.badServerResponse)
    }
}
