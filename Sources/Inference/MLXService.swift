import Darwin
import Foundation
import LLMServerModels
import MLX
import MLXEmbedders
import MLXHuggingFace
@preconcurrency import MLXLMCommon
import Tokenizers

private struct ModelQuantizationConfig: Decodable {
    struct Quantization: Decodable {
        let bits: Int?
    }

    let quantization: Quantization?
}

public final class MLXService: ModelService, @unchecked Sendable {
    private actor SpeculativeDiagnostics {
        private var resolution: SpeculativeDecodingResolution
        private var lastGenerationStats: GenerationRuntimeStats?

        init(profile: SpeculativeDecodingProfile) {
            resolution = .init(profile: profile, fallbackReason: "no speculative decoding request has run")
        }

        func update(_ resolution: SpeculativeDecodingResolution) {
            self.resolution = resolution
        }

        func current() -> SpeculativeDecodingResolution {
            resolution
        }

        func recordGenerationStats(_ stats: GenerationRuntimeStats) {
            lastGenerationStats = stats.withBlockSize(resolution.strategy?.blockSize)
        }

        func lastGenerationStatsSnapshot() -> GenerationRuntimeStats? {
            lastGenerationStats
        }
    }

    private actor ActiveModelDiagnostics {
        private var modelID: String?

        func update(modelID: String) {
            self.modelID = modelID
        }

        func current() -> String? {
            modelID
        }

        func clear() {
            modelID = nil
        }
    }

    private enum DistributedRuntimeProbe {
        private typealias ProbeFunction = @convention(c) (UnsafePointer<CChar>?) -> Bool

        static func backendAvailable(named backend: String?) -> Bool {
            guard let handle = dlopen(nil, RTLD_NOW) else {
                return false
            }
            defer { dlclose(handle) }
            guard let symbol = dlsym(handle, "mlx_distributed_is_available") else {
                return false
            }
            let function = unsafeBitCast(symbol, to: ProbeFunction.self)
            guard let backend else {
                return function(nil)
            }
            return backend.withCString { function($0) }
        }
    }

    private actor EmbeddingRuntime {
        private var containers: [String: EmbedderModelContainer] = [:]

        func embeddings(
            modelPath: String,
            texts: [String]
        ) async throws -> ([[Float]], Int) {
            let container = try await container(for: modelPath)
            return await container.perform { context in
                MLXInferenceStream.withLock {
                    let model = context.model
                    let tokenizer = context.tokenizer
                    let pooling = context.pooling
                    let tokenized = texts.map { tokenizer.encode(text: $0, addSpecialTokens: true) }
                    let maxLength = tokenized.reduce(into: 1) { current, tokens in
                        current = max(current, tokens.count)
                    }
                    let eosTokenId = tokenizer.eosTokenId ?? 0
                    let padded = MLX.stacked(tokenized.map { tokens in
                        MLXArray(tokens + Array(repeating: eosTokenId, count: maxLength - tokens.count))
                    })
                    let mask = (padded .!= eosTokenId)
                    let tokenTypes = MLXArray.zeros(like: padded)
                    let result = pooling(
                        model(padded, positionIds: nil, tokenTypeIds: tokenTypes, attentionMask: mask),
                        mask: mask,
                        normalize: true,
                        applyLayerNorm: true
                    )
                    result.eval()
                    let embeddings = result.map { $0.asArray(Float.self) }
                    let promptTokens = tokenized.reduce(0) { $0 + $1.count }
                    return (embeddings, promptTokens)
                }
            }
        }

        private func container(for modelPath: String) async throws -> EmbedderModelContainer {
            if let existing = containers[modelPath] {
                return existing
            }
            let loaded = try await EmbedderModelFactory.shared.loadContainer(
                from: URL(fileURLWithPath: modelPath),
                using: #huggingFaceTokenizerLoader()
            )
            containers[modelPath] = loaded
            return loaded
        }

        func clearAll() {
            containers.removeAll()
        }
    }

    private let discovery: ModelDiscovery
    private let runtime: any GenerationSessionManaging
    private let modelsDirectory: String
    private let distributedInference: DistributedInferenceConfig
    private let streamMode: MLXStreamMode
    private let appliedWiredLimitMB: Int?
    private let speculativeDecodingProfile: SpeculativeDecodingProfile
    private let speculativeBlockSize: Int
    private let runtimeProfile: RuntimeProfile
    private let draftModelPaths: [String: String]
    private let prefixCachePolicy: PrefixCachePolicy
    private let speculativeResolver: SpeculativeDecodingResolver
    private let speculativeDiagnostics: SpeculativeDiagnostics
    private let activeModelDiagnostics = ActiveModelDiagnostics()
    private let embeddingRuntime = EmbeddingRuntime()
    private let latencyTracker = RollingLatencyTracker()
    private var listingCache: (path: String, mtime: Date?, models: [ModelInfo])?

    public init(
        modelsDirectory: String,
        discovery: ModelDiscovery = ModelDiscovery(),
        runtime: (any GenerationSessionManaging)? = nil,
        maxConcurrentInferenceSlots: Int = 1,
        enableCompiledBatchDecodeMultiSlot: Bool = false,
        maxInferenceQueueDepth: Int = 10,
        idleTimeoutSeconds: Int = 0,
        maxCachedModels: Int = 1,
        kvCachePolicy: KVCachePolicy = .auto,
        localTopP: Float? = nil,
        localKVBits: Int? = nil,
        localKVGroupSize: Int? = nil,
        localQuantizedKVStart: Int? = nil,
        localMaxKVSize: Int? = nil,
        localPrefillStepSize: Int? = nil,
        localStreamMode: MLXStreamMode = .scopedNewStream,
        runtimeProfile: RuntimeProfile = .balanced,
        speculativeDecodingProfile: SpeculativeDecodingProfile = .off,
        speculativeBlockSize: Int = SpeculativeDecodingLimits.defaultBlockSize,
        draftModelPaths: [String: String] = [:],
        prefixCachePolicy: PrefixCachePolicy = .init(),
        appliedWiredLimitMB: Int? = nil,
        distributedInference: DistributedInferenceConfig = .init(),
        maxPromptTokens: Int? = nil,
        maxQueueWaitMs: Double? = nil,
        maxCarriedSessions: Int = 1,
        implicitSessionReuseFromUser: Bool = true,
        implicitSessionReuseFromPrefix: Bool = false
    ) {
        self.discovery = discovery
        streamMode = localStreamMode
        self.appliedWiredLimitMB = appliedWiredLimitMB
        self.speculativeDecodingProfile = speculativeDecodingProfile
        self.speculativeBlockSize = SpeculativeDecodingLimits.clampBlockSize(speculativeBlockSize)
        self.runtimeProfile = runtimeProfile
        self.draftModelPaths = draftModelPaths
        self.prefixCachePolicy = prefixCachePolicy
        speculativeResolver = .init(discovery: discovery)
        speculativeDiagnostics = .init(profile: speculativeDecodingProfile)
        if let runtime {
            self.runtime = runtime
        } else {
            let backend = MLXGenerationBackend(
                idleTimeoutSeconds: idleTimeoutSeconds,
                maxCachedModels: maxCachedModels,
                maxConcurrentInferenceSlots: maxConcurrentInferenceSlots,
                compiledDecodeMultiSlotEnabled: enableCompiledBatchDecodeMultiSlot,
                kvCachePolicy: kvCachePolicy,
                prefixCachePolicy: prefixCachePolicy,
                runtimeOverrides: .init(
                    profile: runtimeProfile,
                    topP: localTopP,
                    kvBits: localKVBits,
                    kvGroup: localKVGroupSize,
                    quantStart: localQuantizedKVStart,
                    maxKV: localMaxKVSize,
                    prefillStep: localPrefillStepSize,
                    streamMode: localStreamMode
                ),
                streamMode: localStreamMode,
                maxPromptTokens: maxPromptTokens,
                residencyBudget: ModelResidencyBudget.resolve(
                    installedRAMBytes: Int64(ProcessInfo.processInfo.physicalMemory),
                    wiredLimitMB: appliedWiredLimitMB
                ),
                maxCarriedSessions: maxCarriedSessions,
                implicitSessionReuseFromUser: implicitSessionReuseFromUser,
                implicitSessionReuseFromPrefix: implicitSessionReuseFromPrefix
            )
            self.runtime = GenerationSessionManager(
                generationBackend: backend,
                maxConcurrentSlots: maxConcurrentInferenceSlots,
                maxQueueDepth: maxInferenceQueueDepth,
                maxQueueWaitMs: maxQueueWaitMs
            )
        }
        self.modelsDirectory = modelsDirectory
        self.distributedInference = distributedInference
    }

    public func listModels() async -> [ModelInfo] {
        await listModels(detail: .listing)
    }

    public func listModels(detail: ModelScanDetail) async -> [ModelInfo] {
        discovery.scanModels(at: modelsDirectory, detail: detail).filter { model in
            // Drafter sidecars (MTP, DFlash) are speculative-decoding
            // components, not chat targets: the resolver still discovers
            // them from the full scan, but clients must not select them as
            // models (production saw exactly that fail).
            !discovery.isDrafterSidecar(at: URL(fileURLWithPath: model.path))
        }
    }

    public func createEmbeddings(
        request: OpenAIModels.EmbeddingRequest,
        priority _: RequestPriority
    ) async throws -> OpenAIModels.EmbeddingResponse {
        guard let modelPath = resolveModelPath(request.model) else {
            throw MLXServiceError.modelNotFound(request.model)
        }
        await activeModelDiagnostics.update(modelID: request.model)

        let inputs = request.input.values
        guard !inputs.isEmpty else {
            throw MLXServiceError.emptyEmbeddingInput
        }

        let encodingFormat = request.encodingFormat?.lowercased() ?? "float"
        guard encodingFormat == "float" else {
            throw MLXServiceError.unsupportedEmbeddingEncodingFormat(encodingFormat)
        }

        let (vectors, promptTokens) = try await MLXInferenceStream.withDefaultStream { @Sendable in
            try await self.embeddingRuntime.embeddings(modelPath: modelPath, texts: inputs)
        }
        let data = vectors.enumerated().map { index, embedding in
            OpenAIModels.EmbeddingData(embedding: embedding, index: index)
        }
        return OpenAIModels.EmbeddingResponse(
            data: data,
            model: request.model,
            usage: .init(promptTokens: promptTokens, completionTokens: 0, totalTokens: promptTokens)
        )
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        try await completeChat(request: request, priority: .normal)
    }

    public func completeChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> OpenAIModels.ChatCompletionResponse {
        guard let modelPath = resolveModelPath(request.model) else {
            throw MLXServiceError.modelNotFound(request.model)
        }
        try validateModelConfig(at: modelPath)
        await activeModelDiagnostics.update(modelID: request.model)

        let (generation, resolution) = generationParameters(for: request, priority: priority)
        await speculativeDiagnostics.update(resolution)

        do {
            let result = try await runtime.respondWithToolsAndUsage(
                modelPath: modelPath,
                modelName: request.model,
                messages: request.messages,
                generation: generation,
                stopSequences: request.stop ?? [],
                tools: request.tools ?? [],
                toolChoice: request.toolChoice?.runtimeChoice
            )
            if let stats = result.generationStats {
                await speculativeDiagnostics.recordGenerationStats(stats)
            }

            let choiceLogprobs: OpenAIModels.ChoiceLogprobs? = result.logprobs.isEmpty ? nil :
                OpenAIModels.ChoiceLogprobs(content: result.logprobs.map { data in
                    OpenAIModels.TokenLogprob(
                        token: data.token,
                        logprob: data.logprob,
                        bytes: nil,
                        topLogprobs: data.topLogprobs.map { e in
                            OpenAIModels.TopLogprob(token: e.token, logprob: e.logprob)
                        }
                    )
                })

            return OpenAIModels.ChatCompletionResponse(
                id: "chatcmpl-\(UUID().uuidString.prefix(8))",
                created: Int64(Date().timeIntervalSince1970),
                model: request.model,
                choices: [OpenAIModels.Choice(
                    index: 0,
                    message: OpenAIModels.ChatMessage(
                        role: "assistant",
                        content: .text(result.text),
                        reasoningContent: result.reasoningText.isEmpty ? nil : result.reasoningText
                    ),
                    finishReason: "stop",
                    logprobs: choiceLogprobs
                )],
                usage: OpenAIModels.Usage(
                    promptTokens: result.promptTokens,
                    completionTokens: result.completionTokens,
                    totalTokens: result.promptTokens + result.completionTokens,
                    xLoopDetected: result.loopDetected ? true : nil,
                    xQueueWaitMs: result.queueWaitMs,
                    promptTokensDetails: result.cachedTokens > 0 ? .init(cachedTokens: result.cachedTokens) : nil
                )
            )
        } catch let invocation as ServiceToolInvocation {
            let toolCalls = toolCalls(from: invocation)
            let promptTokens = invocation.promptTokens ?? 0
            let completionTokens = invocation.completionTokens ?? 0
            return OpenAIModels.ChatCompletionResponse(
                id: "chatcmpl-\(UUID().uuidString.prefix(8))",
                created: Int64(Date().timeIntervalSince1970),
                model: request.model,
                choices: [OpenAIModels.Choice(
                    index: 0,
                    message: OpenAIModels.ChatMessage(
                        role: "assistant",
                        content: .text(""),
                        toolCalls: toolCalls
                    ),
                    finishReason: "tool_calls"
                )],
                usage: OpenAIModels.Usage(
                    promptTokens: promptTokens,
                    completionTokens: completionTokens,
                    totalTokens: promptTokens + completionTokens,
                    xQueueWaitMs: invocation.queueWaitMs,
                    promptTokensDetails: (invocation.cachedTokens ?? 0) > 0
                        ? .init(cachedTokens: invocation.cachedTokens ?? 0)
                        : nil
                )
            )
        }
    }

    public func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request, priority: .normal)
    }

    public func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        guard let modelPath = resolveModelPath(request.model) else {
            throw MLXServiceError.modelNotFound(request.model)
        }
        try validateModelConfig(at: modelPath)
        await activeModelDiagnostics.update(modelID: request.model)

        let (generation, resolution) = generationParameters(for: request, priority: priority)
        await speculativeDiagnostics.update(resolution)
        let eventStream = try await runtime.streamEventsWithTools(
            modelPath: modelPath,
            modelName: request.model,
            messages: request.messages,
            generation: generation,
            stopSequences: request.stop ?? [],
            tools: request.tools ?? [],
            toolChoice: request.toolChoice?.runtimeChoice
        )

        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)
        let model = request.model
        return makeChatChunkStream(eventStream: eventStream, id: id, created: created, model: model)
    }

    public func streamNormalizedEvents(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        try await streamNormalizedEvents(request: request, priority: .normal)
    }

    public func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        guard let modelPath = resolveModelPath(request.model) else {
            throw MLXServiceError.modelNotFound(request.model)
        }
        try validateModelConfig(at: modelPath)
        await activeModelDiagnostics.update(modelID: request.model)

        let (generation, resolution) = generationParameters(for: request, priority: priority)
        await speculativeDiagnostics.update(resolution)
        let eventStream = try await runtime.streamEventsWithTools(
            modelPath: modelPath,
            modelName: request.model,
            messages: request.messages,
            generation: generation,
            stopSequences: request.stop ?? [],
            tools: request.tools ?? [],
            toolChoice: request.toolChoice?.runtimeChoice
        )
        return makeNormalizedEventStream(eventStream: eventStream)
    }

    public func queueDepth() async -> Int {
        await runtime.pendingQueueDepth()
    }

    public func pendingQueueDepth() async -> Int {
        await runtime.pendingQueueDepth()
    }

    public func activeSlotCount() async -> Int {
        await runtime.activeSlotCount()
    }

    public func queueCapacity() async -> Int {
        await runtime.queueCapacity()
    }

    public func slotCapacity() async -> Int {
        await runtime.slotCapacity()
    }

    public func queueStatusSnapshot() async -> QueueStatusSnapshot {
        await runtime.queueStatusSnapshot()
    }

    public func prefixCacheStats() async -> PrefixCacheStats {
        await runtime.prefixCacheStats()
    }

    public func unloadCachedModels() async throws -> [String] {
        let snapshot = await runtime.queueStatusSnapshot()
        if snapshot.activeSlots > 0 || snapshot.queueDepth > 0 {
            throw ModelUnloadError.inferenceBusy
        }
        await embeddingRuntime.clearAll()
        await activeModelDiagnostics.clear()
        return await runtime.unloadAllCachedModels()
    }

    public func localRuntimeDiagnostics() async -> LocalRuntimeDiagnostics {
        let backendIdentifier = await runtime.backendIdentifier()
        let speculative = await speculativeDiagnostics.current()
        let lastGenerationStats = await speculativeDiagnostics.lastGenerationStatsSnapshot()
        let activeModelID = await activeModelDiagnostics.current()
        let queueStatus = await runtime.queueStatusSnapshot()
        let cacheStats = await runtime.prefixCacheStats()
        let rollingLatency = await latencyTracker.diagnostics()
        return LocalRuntimeDiagnostics(
            backendIdentifier: backendIdentifier.rawValue,
            streamMode: streamMode,
            appliedWiredLimitMB: appliedWiredLimitMB,
            speculativeProfile: speculative.profile,
            speculativeActive: speculative.isActive,
            activeDraftStrategy: speculative.strategy?.kindName,
            activeDrafterPath: speculative.drafterPath,
            speculativeFallbackReason: speculative.fallbackReason,
            activeModelID: activeModelID,
            runtimeProfile: runtimeProfile,
            queueStatus: queueStatus,
            cacheStats: cacheStats,
            mlxMemoryCacheLimitBytes: Memory.cacheLimit,
            rollingLatency: rollingLatency,
            lastGenerationStats: lastGenerationStats,
            speculativeBlockSize: speculativeBlockSize
        )
    }

    public func localMemoryDiagnostics() async -> MemoryDiagnostics {
        MemoryDiagnostics(
            physicalMemoryBytes: Int64(ProcessInfo.processInfo.physicalMemory),
            mlxMemoryCacheLimitBytes: Memory.cacheLimit,
            appliedWiredLimitMB: appliedWiredLimitMB
        )
    }

    public func distributedInferenceDiagnostics() async -> DistributedInferenceDiagnostics {
        let anyBackend = DistributedRuntimeProbe.backendAvailable(named: nil)
        let jacclAvailable = DistributedRuntimeProbe.backendAvailable(named: "jaccl")
        let mode = distributedInference.mode
        return DistributedInferenceDiagnostics.evaluationOnly(
            configuredMode: mode,
            discoveryEnabled: distributedInference.discoveryEnabled,
            staticPeerCount: distributedInference.staticPeers.count,
            trustMode: distributedInference.trustMode,
            jacclAvailable: jacclAvailable,
            anyDistributedBackendAvailable: anyBackend,
            recommendedAction: distributedRecommendation(for: mode, anyBackendAvailable: anyBackend),
            notes: distributedNotes(
                mode: mode,
                jacclAvailable: jacclAvailable,
                anyBackendAvailable: anyBackend
            )
        )
    }

    private func resolveModelPath(_ modelID: String) -> String? {
        let parts = modelID.split(separator: "/").map(String.init)
        let url = parts.reduce(URL(fileURLWithPath: modelsDirectory)) { partial, component in
            partial.appendingPathComponent(component)
        }

        let rootPath = URL(fileURLWithPath: modelsDirectory).standardized.path
        let candidatePath = url.standardized.path
        guard
            candidatePath.hasPrefix(rootPath + "/") || candidatePath == rootPath,
            discovery.isValidModel(at: url) else
        {
            return nil
        }

        return candidatePath
    }

    private func modelsDirectoryModificationDate() -> Date? {
        if
            let attrs = try? FileManager.default.attributesOfItem(atPath: modelsDirectory),
            let date = attrs[.modificationDate] as? Date
        {
            return date
        }
        return nil
    }

    private func cachedModelsListing() -> [ModelInfo] {
        let mtime = modelsDirectoryModificationDate()
        if
            let listingCache,
            listingCache.path == modelsDirectory,
            listingCache.mtime == mtime
        {
            return listingCache.models
        }
        let models = discovery.scanModels(at: modelsDirectory, detail: .listing)
        listingCache = (modelsDirectory, mtime, models)
        return models
    }

    private func validateModelConfig(at path: String) throws {
        let configURL = URL(fileURLWithPath: path).appendingPathComponent("config.json")
        guard
            let data = try? Data(contentsOf: configURL),
            let config = try? JSONDecoder.json5().decode(ModelQuantizationConfig.self, from: data),
            let bits = config.quantization?.bits else
        {
            return
        }
        let supported = [2, 3, 4, 5, 6, 8]
        guard supported.contains(bits) else {
            throw MLXServiceError.unsupportedQuantization(bits)
        }
    }

    private func generationParameters(
        for request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) -> (GenerationParameters, SpeculativeDecodingResolution) {
        let resolution = speculativeResolver.resolve(
            request: request,
            modelsDirectory: modelsDirectory,
            profile: speculativeDecodingProfile,
            draftModelPaths: draftModelPaths,
            cachedListing: cachedModelsListing(),
            defaultBlockSize: speculativeBlockSize
        )
        let parameters = GenerationParameters(
            temperature: Float(request.temperature ?? 0.7),
            maxTokens: request.maxTokens ?? 2048,
            topPOverride: request.topP.map(Float.init),
            topKOverride: request.topK,
            minPOverride: request.minP.map(Float.init),
            repetitionPenalty: request.repetitionPenalty.map(Float.init),
            presencePenalty: request.presencePenalty.map(Float.init),
            frequencyPenalty: request.frequencyPenalty.map(Float.init),
            sessionId: request.sessionId,
            cacheHint: nil,
            clientSessionId: ConversationSessionKey.effective(
                sessionID: request.sessionId,
                forwardedSessionID: request.forwardedSessionID
            ),
            user: request.user,
            priority: priority,
            draftModelId: request.draftModel,
            draftModelPath: resolution.drafterPath,
            numDraftTokens: request.numDraftTokens ?? 2,
            topLogprobs: request.topLogprobs,
            enableThinking: request.includeReasoning ?? false,
            thinkingBudgetTokens: request.thinkingBudget,
            draftStrategy: resolution.strategy,
            draftStrategyFromProfile: resolution.strategy != nil
                && request.draftStrategy == nil
                && request.draftModel == nil
        )
        return (parameters, resolution)
    }

    private func distributedRecommendation(for mode: DistributedInferenceMode, anyBackendAvailable: Bool) -> String {
        switch mode {
        case .off:
            "Distributed inference is disabled."
        case .auto, .replica:
            anyBackendAvailable
                ? "Host supports distributed backends; use diagnostics output to validate peers before enabling execution."
                : "Host lacks a ready distributed backend; keep execution local until the environment is prepared."
        case .pipelined:
            "Pipelined mode should be treated as experimental evaluation only until peer orchestration is added."
        case .wired:
            "Wired tensor-parallel mode remains upstream-limited; keep it in evaluation only."
        }
    }

    private func distributedNotes(
        mode: DistributedInferenceMode,
        jacclAvailable: Bool,
        anyBackendAvailable: Bool
    ) -> [String] {
        var notes: [String] = []
        if mode != .off {
            notes.append("LLMServerPlus currently exposes distributed inference as diagnostics/evaluation only.")
            notes
                .append(
                    "Request execution remains local until upstream vmlx distributed runtime support is production-ready."
                )
        }
        if !anyBackendAvailable {
            notes.append("No distributed MLX backend is currently available on this host.")
        }
        if mode == .wired {
            notes.append("vmlx wired/tensor-parallel execution is not fully implemented upstream.")
        }
        if mode == .pipelined {
            notes.append("vmlx TLS pipelined transport is currently limited and should be treated as experimental.")
        }
        if jacclAvailable {
            notes.append("JACCL capability probe passed on this host.")
        }
        return notes
    }

    private func makeChatChunkStream(
        eventStream: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        id: String,
        created: Int64,
        model: String
    ) -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await forwardChatChunks(from: eventStream, to: continuation, id: id, created: created, model: model)
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func forwardChatChunks(
        from eventStream: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        to continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        id: String,
        created: Int64,
        model: String
    ) async {
        guard yieldChatChunk(to: continuation, id: id, created: created, model: model, delta: .init(role: "assistant")) else {
            return
        }

        var toolInvocations: [ServiceToolInvocation] = []
        var pendingLogprobs: [TokenLogprobData] = []
        var queueWaitMs: Double?
        var rejectedToolCalls = 0
        var recordedTTFT = false
        let streamStartedAt = Date()
        do {
            for try await event in eventStream {
                try Task.checkCancellation()
                if case let .generationStats(stats) = event {
                    await speculativeDiagnostics.recordGenerationStats(stats)
                }
                guard
                    handleChatEvent(
                        event,
                        continuation: continuation,
                        id: id,
                        created: created,
                        model: model,
                        toolInvocations: &toolInvocations,
                        pendingLogprobs: &pendingLogprobs,
                        queueWaitMs: &queueWaitMs,
                        rejectedToolCalls: &rejectedToolCalls,
                        streamStartedAt: streamStartedAt,
                        recordedTTFT: &recordedTTFT
                    ) else
                {
                    if case .toolInvocation = event {
                        guard let firstInvocation = toolInvocations.first else { return }
                        throw ServiceToolInvocation(
                            toolName: firstInvocation.toolName,
                            jsonArguments: firstInvocation.jsonArguments,
                            toolCallId: firstInvocation.toolCallId,
                            toolInvocations: toolInvocations
                        )
                    }
                    return
                }
            }
            continuation.finish()
        } catch is CancellationError {
            continuation.finish()
        } catch let invocation as ServiceToolInvocation {
            guard
                yieldToolInvocationChunk(
                    invocation,
                    to: continuation,
                    id: id,
                    created: created,
                    model: model,
                    toolInvocations: toolInvocations
                ) else
            {
                return
            }
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private func handleChatEvent(
        _ event: ModelRuntimeEvent,
        continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        id: String,
        created: Int64,
        model: String,
        toolInvocations: inout [ServiceToolInvocation],
        pendingLogprobs: inout [TokenLogprobData],
        queueWaitMs: inout Double?,
        rejectedToolCalls: inout Int,
        streamStartedAt: Date,
        recordedTTFT: inout Bool
    ) -> Bool {
        switch event {
        case let .scheduling(waitMs):
            queueWaitMs = waitMs
            return true
        case let .tokens(token):
            recordTTFTIfNeeded(streamStartedAt: streamStartedAt, recordedTTFT: &recordedTTFT)
            let logprobs = pendingLogprobs.isEmpty ? nil : buildChoiceLogprobs(from: &pendingLogprobs)
            return yieldChatChunk(
                to: continuation,
                id: id,
                created: created,
                model: model,
                delta: .init(content: token),
                logprobs: logprobs
            )
        case .reasoning:
            recordTTFTIfNeeded(streamStartedAt: streamStartedAt, recordedTTFT: &recordedTTFT)
            return true
        case let .toolInvocation(name, argsJSON):
            toolInvocations.append(ServiceToolInvocation(toolName: name, jsonArguments: argsJSON))
            return false
        case .rejectedToolCall:
            rejectedToolCalls += 1
            return true
        case let .usage(promptTokens, completionTokens, cachedTokens, loopDetected):
            let usage = OpenAIModels.Usage(
                promptTokens: promptTokens,
                completionTokens: completionTokens,
                totalTokens: promptTokens + completionTokens,
                xLoopDetected: loopDetected ? true : nil,
                xQueueWaitMs: queueWaitMs,
                xRejectedToolCalls: rejectedToolCalls > 0 ? rejectedToolCalls : nil,
                promptTokensDetails: cachedTokens > 0 ? .init(cachedTokens: cachedTokens) : nil
            )
            return yieldChatChunk(
                to: continuation,
                id: id,
                created: created,
                model: model,
                delta: .init(),
                finishReason: "stop",
                usage: usage
            )
        case let .tokenLogprobs(data):
            pendingLogprobs.append(data)
            return true
        case .generationStats:
            return true
        }
    }

    private func recordTTFTIfNeeded(streamStartedAt: Date, recordedTTFT: inout Bool) {
        guard !recordedTTFT else { return }
        recordedTTFT = true
        let ttftMs = Date().timeIntervalSince(streamStartedAt) * 1000
        Task { await latencyTracker.recordTTFT(milliseconds: ttftMs) }
    }

    private func yieldToolInvocationChunk(
        _ invocation: ServiceToolInvocation,
        to continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        id: String,
        created: Int64,
        model: String,
        toolInvocations: [ServiceToolInvocation]
    ) -> Bool {
        yieldChatChunk(
            to: continuation,
            id: id,
            created: created,
            model: model,
            delta: .init(toolCalls: toolCalls(from: invocation, fallback: toolInvocations)),
            finishReason: "tool_calls"
        )
    }

    private func toolCalls(
        from invocation: ServiceToolInvocation,
        fallback: [ServiceToolInvocation] = []
    ) -> [OpenAIModels.ToolCall] {
        let invocations = invocation.toolInvocations ?? (fallback.isEmpty ? [invocation] : fallback)
        return invocations.map { toolInvocation in
            OpenAIModels.ToolCall(
                id: toolInvocation.toolCallId ?? "call_\(UUID().uuidString.prefix(8))",
                function: .init(name: toolInvocation.toolName, arguments: toolInvocation.jsonArguments)
            )
        }
    }

    private func buildChoiceLogprobs(from pending: inout [TokenLogprobData]) -> OpenAIModels.ChoiceLogprobs {
        let content = pending.map { data in
            OpenAIModels.TokenLogprob(
                token: data.token,
                logprob: data.logprob,
                bytes: nil,
                topLogprobs: data.topLogprobs.map { e in
                    OpenAIModels.TopLogprob(token: e.token, logprob: e.logprob)
                }
            )
        }
        pending.removeAll()
        return OpenAIModels.ChoiceLogprobs(content: content)
    }

    private func yieldChatChunk(
        to continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        id: String,
        created: Int64,
        model: String,
        delta: OpenAIModels.Delta,
        finishReason: String? = nil,
        usage: OpenAIModels.Usage? = nil,
        logprobs: OpenAIModels.ChoiceLogprobs? = nil
    ) -> Bool {
        let chunk = OpenAIModels.ChatCompletionChunk(
            id: id,
            created: created,
            model: model,
            choices: [OpenAIModels.ChunkChoice(index: 0, delta: delta, finishReason: finishReason, logprobs: logprobs)],
            usage: usage
        )
        if case .terminated = continuation.yield(chunk) {
            return false
        }
        return true
    }

    private func makeNormalizedEventStream(
        eventStream: AsyncThrowingStream<ModelRuntimeEvent, Error>
    ) -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await forwardNormalizedEvents(from: eventStream, to: continuation)
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func forwardNormalizedEvents(
        from eventStream: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        to continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) async {
        var recordedTTFT = false
        let streamStartedAt = Date()
        do {
            for try await event in eventStream {
                try Task.checkCancellation()
                if case let .generationStats(stats) = event {
                    await speculativeDiagnostics.recordGenerationStats(stats)
                }
                guard
                    propagateNormalizedRuntimeEvent(
                        event,
                        streamStartedAt: streamStartedAt,
                        recordedTTFT: &recordedTTFT,
                        to: continuation
                    ) else
                {
                    return
                }
            }
            guard yieldNormalizedEvent(.finish(reason: "stop"), to: continuation) else {
                return
            }
            continuation.finish()
        } catch is CancellationError {
            continuation.finish()
        } catch let invocation as ServiceToolInvocation {
            guard
                yieldNormalizedEvent(
                    .toolInvocation(name: invocation.toolName, argsJSON: invocation.jsonArguments),
                    to: continuation
                ) else
            {
                return
            }
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private func propagateNormalizedRuntimeEvent(
        _ event: ModelRuntimeEvent,
        streamStartedAt: Date,
        recordedTTFT: inout Bool,
        to continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) -> Bool {
        if case .scheduling = event {
            return true
        }
        if case .tokens = event {
            recordTTFTIfNeeded(streamStartedAt: streamStartedAt, recordedTTFT: &recordedTTFT)
        } else if case .reasoning = event {
            recordTTFTIfNeeded(streamStartedAt: streamStartedAt, recordedTTFT: &recordedTTFT)
        }
        return yieldNormalizedEvent(from: event, to: continuation)
    }

    private func yieldNormalizedEvent(
        from event: ModelRuntimeEvent,
        to continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) -> Bool {
        switch event {
        case .scheduling:
            true
        case let .usage(promptTokens, completionTokens, cachedTokens, loopDetected):
            yieldNormalizedEvent(
                .usage(
                    promptTokens: promptTokens,
                    completionTokens: completionTokens,
                    cachedTokens: cachedTokens,
                    loopDetected: loopDetected
                ),
                to: continuation
            )
        default:
            event.normalized.map { yieldNormalizedEvent($0, to: continuation) } ?? true
        }
    }

    private func yieldNormalizedEvent(
        _ event: NormalizedStreamEvent,
        to continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) -> Bool {
        if case .terminated = continuation.yield(event) {
            withUnsafeCurrentTask { task in
                task?.cancel()
            }
            return false
        }
        return true
    }
}

public enum MLXServiceError: Error, Sendable, Equatable, CustomStringConvertible {
    case modelNotFound(String)
    case unsupportedQuantization(Int)
    case emptyEmbeddingInput
    case unsupportedEmbeddingEncodingFormat(String)

    /// Whether this error means the requested model does not exist — callers
    /// map it to HTTP 404 rather than 500.
    public var isModelNotFound: Bool {
        if case .modelNotFound = self {
            return true
        }
        return false
    }

    public var description: String {
        switch self {
        case let .modelNotFound(name):
            "Model not found: \(name)"
        case let .unsupportedQuantization(bits):
            "Model uses \(bits)-bit quantization which is not supported by MLX (supported: 2, 3, 4, 5, 6, 8)"
        case .emptyEmbeddingInput:
            "Embedding input must contain at least one string."
        case let .unsupportedEmbeddingEncodingFormat(format):
            "Embedding encoding_format '\(format)' is not supported. Only 'float' is supported."
        }
    }
}

#if DEBUG || ENABLE_TESTING
    extension MLXService {
        func _testPrefixCachePolicy() -> PrefixCachePolicy {
            prefixCachePolicy
        }
    }
#endif
