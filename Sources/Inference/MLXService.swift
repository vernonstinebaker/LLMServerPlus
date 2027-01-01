import Foundation
import LLMServerModels
import MLX

public final class MLXService: ModelService, @unchecked Sendable {
    let discovery: ModelDiscovery
    let runtime: any GenerationSessionManaging
    let modelsDirectory: String
    let distributedInference: DistributedInferenceConfig
    let streamMode: MLXStreamMode
    let appliedWiredLimitMB: Int?
    let speculativeDecodingProfile: SpeculativeDecodingProfile
    let speculativeBlockSize: Int
    let runtimeProfile: RuntimeProfile
    let draftModelPaths: [String: String]
    let prefixCachePolicy: PrefixCachePolicy
    let speculativeResolver: SpeculativeDecodingResolver
    let speculativeDiagnostics: SpeculativeDiagnostics
    let activeModelDiagnostics = ActiveModelDiagnostics()
    let embeddingRuntime = EmbeddingRuntime()
    let modelConfigValidationCache = ModelConfigValidationCache()
    let latencyTracker = RollingLatencyTracker()
    var listingCache: CachedModelListing?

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
        implicitSessionReuseFromPrefix: Bool = false,
        enablePromptLookup: Bool = false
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
                implicitSessionReuseFromPrefix: implicitSessionReuseFromPrefix,
                enablePromptLookup: enablePromptLookup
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
        guard !inputs.isEmpty else { throw MLXServiceError.emptyEmbeddingInput }
        let encodingFormat = request.encodingFormat?.lowercased() ?? "float"
        guard encodingFormat == "float" else {
            throw MLXServiceError.unsupportedEmbeddingEncodingFormat(encodingFormat)
        }
        let (vectors, promptTokens) = try await MLXInferenceStream.withDefaultStream { @Sendable in
            try await self.embeddingRuntime.embeddings(modelPath: modelPath, texts: inputs)
        }
        let data = vectors.enumerated().map { OpenAIModels.EmbeddingData(embedding: $1, index: $0) }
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
        let generationRequest = try await prepareGenerationRequest(for: request, priority: priority)
        let result = try await runtime.respondWithToolsAndUsage(generationRequest)
        if let stats = result.generationStats {
            await speculativeDiagnostics.recordGenerationStats(stats)
        }
        if !result.toolInvocations.isEmpty {
            return toolCallCompletionResponse(from: result, model: request.model)
        }
        return chatCompletionResponse(from: result, model: request.model)
    }

    public func streamChat(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        try await streamChat(request: request, priority: .normal)
    }

    public func streamChat(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let generationRequest = try await prepareGenerationRequest(for: request, priority: priority)
        let eventStream = try await runtime.streamEventsWithTools(generationRequest)
        return makeChatChunkStream(
            eventStream: eventStream,
            id: "chatcmpl-\(UUID().uuidString.prefix(8))",
            created: Int64(Date().timeIntervalSince1970),
            model: request.model
        )
    }

    public func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        try await streamNormalizedEvents(request: request, priority: .normal)
    }

    public func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        let generationRequest = try await prepareGenerationRequest(for: request, priority: priority)
        let eventStream = try await runtime.streamEventsWithTools(generationRequest)
        return makeNormalizedEventStream(eventStream: eventStream)
    }

    public func unloadCachedModels() async throws -> [String] {
        let snapshot = await runtime.queueStatusSnapshot()
        if snapshot.activeSlots > 0 || snapshot.queueDepth > 0 {
            throw ModelUnloadError.inferenceBusy
        }
        await embeddingRuntime.clearAll()
        await activeModelDiagnostics.clear()
        await modelConfigValidationCache.clearAll()
        return await runtime.unloadAllCachedModels()
    }
}

public extension MLXService {
    func pendingQueueDepth() async -> Int {
        await runtime.pendingQueueDepth()
    }

    func queueStatusSnapshot() async -> QueueStatusSnapshot {
        await runtime.queueStatusSnapshot()
    }

    func prefixCacheStats() async -> PrefixCacheStats {
        await runtime.prefixCacheStats()
    }
}

#if DEBUG || ENABLE_TESTING
    extension MLXService {
        func _testPrefixCachePolicy() -> PrefixCachePolicy {
            prefixCachePolicy
        }

        func _testHasListingCache() -> Bool {
            listingCache != nil
        }
    }
#endif
