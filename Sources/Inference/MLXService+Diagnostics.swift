import Foundation
import LLMServerModels
import MLX

public extension MLXService {
    func localRuntimeDiagnostics() async -> LocalRuntimeDiagnostics {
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

    func localMemoryDiagnostics() async -> MemoryDiagnostics {
        MemoryDiagnostics(
            physicalMemoryBytes: Int64(ProcessInfo.processInfo.physicalMemory),
            mlxMemoryCacheLimitBytes: Memory.cacheLimit,
            appliedWiredLimitMB: appliedWiredLimitMB
        )
    }

    func residentModelsSnapshot() async -> [ResidentModelSnapshot] {
        await runtime.residentModelsSnapshot()
    }

    func localMetricsSnapshot() async -> LocalMetricsSnapshot {
        async let queueStatus = runtime.queueStatusSnapshot()
        async let prefixCache = runtime.prefixCacheStats()
        async let residentModels = runtime.residentModelsSnapshot()
        let resolvedResident = await residentModels
        let weightsBytes = resolvedResident.reduce(Int64(0)) { partial, entry in
            partial + (entry.state == .ready ? entry.weightsBytes : 0)
        }
        let memory = MLXMemorySnapshot(
            activeBytes: Int64(Memory.activeMemory),
            cacheBytes: Int64(Memory.cacheMemory),
            peakBytes: Int64(Memory.peakMemory),
            cacheLimitBytes: Int64(Memory.cacheLimit),
            residentWeightsBytes: weightsBytes,
            appliedWiredLimitBytes: appliedWiredLimitMB.map { Int64($0) * 1024 * 1024 }
        )
        return await metricsCollector.snapshot(MetricsSnapshotInputs(
            queueStatus: queueStatus,
            prefixCache: prefixCache,
            residentModels: resolvedResident,
            memory: memory
        ))
    }

    func distributedInferenceDiagnostics() async -> DistributedInferenceDiagnostics {
        let anyBackend = DistributedRuntimeProbe.backendAvailable(named: nil)
        let jacclAvailable = DistributedRuntimeProbe.backendAvailable(named: "jaccl")
        let mode = distributedInference.mode
        return DistributedInferenceDiagnostics.evaluationOnly(
            config: distributedInference,
            jacclAvailable: jacclAvailable,
            anyDistributedBackendAvailable: anyBackend,
            recommendedAction: DistributedRuntimeProbe.recommendation(for: mode, anyBackendAvailable: anyBackend),
            notes: DistributedRuntimeProbe.notes(
                mode: mode,
                jacclAvailable: jacclAvailable,
                anyBackendAvailable: anyBackend
            )
        )
    }

    internal func prepareGenerationRequest(
        for request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) async throws -> GenerationRequest {
        guard let modelPath = resolveModelPath(request.model) else {
            throw MLXServiceError.modelNotFound(request.model)
        }
        try await validateModelConfig(at: modelPath)
        await activeModelDiagnostics.update(modelID: request.model)
        let (generation, resolution) = generationParameters(for: request, priority: priority)
        await speculativeDiagnostics.update(resolution)
        return GenerationRequest(
            modelPath: modelPath,
            modelName: request.model,
            messages: request.messages,
            generation: generation,
            stopSequences: request.stop ?? [],
            tools: request.tools ?? [],
            toolChoice: request.toolChoice?.runtimeChoice
        )
    }

    internal func resolveModelPath(_ modelID: String) -> String? {
        let parts = modelID.split(separator: "/").map(String.init)
        let url = parts.reduce(URL(fileURLWithPath: modelsDirectory)) { $0.appendingPathComponent($1) }
        let rootPath = URL(fileURLWithPath: modelsDirectory).standardized.path
        let candidatePath = url.standardized.path
        guard
            candidatePath.hasPrefix(rootPath + "/") || candidatePath == rootPath,
            discovery.isValidModel(at: url) else { return nil }
        return candidatePath
    }

    private func cachedModelsListing() -> [ModelInfo] {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: modelsDirectory))?[.modificationDate] as? Date
        if let listingCache, listingCache.path == modelsDirectory, listingCache.mtime == mtime {
            return listingCache.models
        }
        let models = discovery.scanModels(at: modelsDirectory, detail: .listing)
        listingCache = CachedModelListing(path: modelsDirectory, mtime: mtime, models: models)
        return models
    }

    private func validateModelConfig(at path: String) async throws {
        try await modelConfigValidationCache.validate(at: path)
    }

    private func generationParameters(
        for request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority
    ) -> (GenerationParameters, SpeculativeDecodingResolution) {
        let hasDraftOverride = request.draftStrategy != nil
            || request.drafterPath != nil
            || request.draftModel != nil
        let cachedListing = (speculativeDecodingProfile != .off || hasDraftOverride)
            ? cachedModelsListing()
            : nil
        let resolution = speculativeResolver.resolve(
            request: request,
            modelsDirectory: modelsDirectory,
            profile: speculativeDecodingProfile,
            draftModelPaths: draftModelPaths,
            cachedListing: cachedListing,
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
            thinking: request.includeReasoning.map(ThinkingPreference.init) ?? .disabled,
            thinkingBudgetTokens: request.thinkingBudget,
            reasoningEffort: request.reasoningEffort,
            draftStrategy: resolution.strategy,
            draftStrategyFromProfile: resolution.strategy != nil
                && request.draftStrategy == nil
                && request.draftModel == nil
        )
        return (parameters, resolution)
    }
}
