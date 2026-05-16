import CoreImage
import Foundation
import HuggingFace
import LLMServerModels
import MLX
import MLXHuggingFace
import MLXLLM
@preconcurrency import MLXLMCommon
import MLXVLM
import OSLog
import Tokenizers

private let backendLog = Logger(subsystem: "LLMServerPlus", category: "MLXGenerationBackend")

public actor MLXGenerationBackend: GenerationBackend {
    private struct ModelEntry {
        let container: ModelContainer
        let weightsSizeBytes: Int64
    }

    private struct GenerationTicketPlan {
        let ticket: WiredMemoryTicket?
    }

    private var modelCache: [String: ModelEntry] = [:]
    private var loadingTasks: [String: Task<ModelEntry, Error>] = [:]
    private var cachedConfig: RuntimeConfig?
    private let progressTracker: any InferenceProgress
    private var lastUsedAt: [String: Date] = [:]
    private var idleEvictionTasks: [String: Task<Void, Never>] = [:]
    private let idleTimeoutSeconds: Int
    private let maxCachedModels: Int
    private let kvCachePolicy: KVCachePolicy
    private let runtimeOverrides: RuntimeConfig.Overrides
    private var cacheStats: PrefixCacheStats = .init()
    private let maxPrefixKeyTokens: Int
    private let metalGate: MetalGate

    public init(
        progressTracker: any InferenceProgress = NullInferenceProgress(),
        idleTimeoutSeconds: Int = 0,
        maxCachedModels: Int = 1,
        maxPrefixKeyTokens: Int = 512,
        kvCachePolicy: KVCachePolicy = .auto,
        runtimeOverrides: RuntimeConfig.Overrides = .init(),
        metalGate: MetalGate = MetalGate()
    ) {
        self.progressTracker = progressTracker
        self.idleTimeoutSeconds = idleTimeoutSeconds
        self.maxCachedModels = maxCachedModels
        self.kvCachePolicy = kvCachePolicy
        self.runtimeOverrides = runtimeOverrides
        self.maxPrefixKeyTokens = maxPrefixKeyTokens
        self.metalGate = metalGate
    }

    public func unloadModel(name: String) async {
        idleEvictionTasks[name]?.cancel()
        idleEvictionTasks.removeValue(forKey: name)
        lastUsedAt.removeValue(forKey: name)
        modelCache[name]?.container.cacheCoordinator?.clear()
        modelCache.removeValue(forKey: name)
        loadingTasks[name]?.cancel()
        loadingTasks.removeValue(forKey: name)
        cachedConfig = nil
        await metalGate.withAccess {
            Stream.gpu.synchronize()
            Memory.clearCache()
        }
    }

    public func unloadAllModels(except name: String? = nil) async {
        for modelName in idleEvictionTasks.keys where modelName != name {
            idleEvictionTasks[modelName]?.cancel()
            idleEvictionTasks.removeValue(forKey: modelName)
            lastUsedAt.removeValue(forKey: modelName)
        }
        for modelName in modelCache.keys where modelName != name {
            modelCache[modelName]?.container.cacheCoordinator?.clear()
            modelCache.removeValue(forKey: modelName)
        }
        for (modelName, task) in loadingTasks where modelName != name {
            task.cancel()
            loadingTasks.removeValue(forKey: modelName)
        }
        cachedConfig = nil
        await metalGate.withAccess {
            Stream.gpu.synchronize()
            Memory.clearCache()
        }
    }

    public func preloadModel(at path: String, name: String) async throws {
        _ = try await loadContainer(modelPath: path, name: name)
    }

    public func invalidateSession(id: String) async {
        for entry in modelCache.values {
            entry.container.cacheCoordinator?.clear()
        }
    }

    public nonisolated func generate(
        requestId: String,
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let task = Task {
            do {
                let source = try await runGeneration(
                    requestId: requestId,
                    modelPath: modelPath,
                    modelName: modelName,
                    messages: messages,
                    parameters: parameters,
                    stopSequences: stopSequences,
                    tools: tools,
                    toolChoice: toolChoice
                )
                for try await event in source {
                    continuation.yield(event)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { @Sendable _ in task.cancel() }
        return stream
    }

    /// Detect whether the chat template pre-injected a reasoning open-tag at the end of the prompt.
    /// Returns the tag name (e.g. `"think"`) when the decoded prompt tail ends with `<tag>` or `<tag>\n`.
    private func detectedPreInjectedReasoningTag(promptTokens: [Int], tokenizer: any MLXLMCommon.Tokenizer) -> String? {
        let tailCount = min(24, promptTokens.count)
        guard tailCount > 0 else { return nil }
        let tailTokens = Array(promptTokens.suffix(tailCount))
        let decoded = tokenizer.decode(tokenIds: tailTokens)
        let trimmed = decoded.hasSuffix("\n") ? String(decoded.dropLast()) : decoded
        return ["think", "thinking"].first { trimmed.hasSuffix("<\($0)>") }
    }

    private func runGeneration(
        requestId: String,
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?,
        isRetry: Bool = false
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        if Task.isCancelled { throw CancellationError() }

        let entry = try await loadContainer(modelPath: modelPath, name: modelName)
        let runtimeConfig = await getConfig()
        let systemContent = messages.first(where: { $0.role == "system" })?.textContent ?? ""
        let toolNames = tools.map(\.function.name)
        let requestHasImages = messages.contains { !$0.imageURLs.isEmpty }

        let mlxMessages = mapOpenAIChatToMLX(messages)
        let toolsSpec = makeTokenizerTools(tools: tools, toolChoice: toolChoice)
        nonisolated(unsafe) let capturedMessages = mlxMessages
        let capturedToolsSpec = toolsSpec
        let buildChat: @Sendable () -> [MLXLMCommon.Chat.Message] = { capturedMessages }
        let buildTools: @Sendable () -> [[String: any Sendable]]? = { capturedToolsSpec }

        let prefixTokens: [Int] = if !requestHasImages, parameters.cacheHint == nil {
            await (try? MLXGenerationEngine.tokenizeMessages(
                container: entry.container,
                buildChat: buildChat,
                buildToolsSpec: buildTools
            )) ?? []
        } else {
            []
        }
        let ticketPlan = makeGenerationTicketPlan(
            entry: entry,
            messages: mlxMessages,
            generation: parameters,
            promptTokenCount: prefixTokens.count
        )

        let extendedPrefixHash = parameters.cacheHint ?? computePrefixHash(
            systemContent: systemContent,
            toolNames: toolNames,
            prefixTokens: Array(prefixTokens.prefix(maxPrefixKeyTokens))
        )

        let logprobChannel: LogprobSideChannel? = parameters.topLogprobs.map { _ in LogprobSideChannel() }

        let draftEntry: ModelEntry? = if
            let draftPath = parameters.draftModelPath,
            let draftId = parameters.draftModelId
        {
            try? await loadContainer(modelPath: draftPath, name: draftId)
        } else {
            nil
        }

        let thinkingContext: [String: any Sendable]? = parameters.enableThinking.map { ["enable_thinking": $0] }

        let stopSeqs = effectiveStopSequences(stopSequences, tools: tools)

        do {
            await progressTracker.prefillWillStart(tokenCount: 0)
            await metalGate.enter()
            let (
                rawStream,
                tokenizer,
                _,
                promptTokens,
                generationTask,
                toolCallFormat,
                _,
                _,
                cachedTokenCount
            ) = try await MLXGenerationEngine.prepareAndGenerate(
                container: entry.container,
                buildChat: buildChat,
                buildToolsSpec: buildTools,
                generation: parameters,
                runtime: runtimeConfig,
                existingCache: nil,
                cachedTokens: nil,
                draftContainer: draftEntry?.container,
                numDraftTokens: parameters.numDraftTokens,
                logprobChannel: logprobChannel,
                wiredMemoryTicket: ticketPlan.ticket,
                additionalContext: thinkingContext,
                cacheCoordinator: entry.container.cacheCoordinator
            )
            let gatedGenerationTask = Task<Void, Never> {
                await withTaskCancellationHandler {
                    await generationTask.value
                } onCancel: {
                    generationTask.cancel()
                }
                await metalGate.exit()
            }
            await progressTracker.prefillWillStart(tokenCount: promptTokens.count)

            let preInjectedTag = detectedPreInjectedReasoningTag(
                promptTokens: promptTokens, tokenizer: tokenizer
            )
            return StreamAccumulator.accumulate(
                events: rawStream,
                tokenizer: tokenizer,
                stopSequences: stopSeqs,
                tools: tools,
                toolCallFormat: toolCallFormat,
                toolsSpec: toolsSpec,
                promptTokenCount: promptTokens.count,
                cachedTokenCount: cachedTokenCount,
                generationTask: gatedGenerationTask,
                progressTracker: progressTracker,
                logprobChannel: logprobChannel,
                preInjectedReasoningTag: preInjectedTag
            ).asAsyncThrowingStream()
        } catch {
            await metalGate.exit()
            await progressTracker.prefillDidFinish()
            throw error
        }
    }

    private func loadContainer(modelPath: String, name: String) async throws -> ModelEntry {
        await prepareForModelSwitch(to: name)

        if let existing = modelCache[name] {
            lastUsedAt[name] = Date()
            scheduleIdleEviction(for: name)
            return existing
        }

        if let loadingTask = loadingTasks[name] {
            return try await loadingTask.value
        }

        let task = Task<ModelEntry, Error> {
            let url = URL(fileURLWithPath: modelPath)
            let isVLM = isVisionModel(at: url)
            let container: ModelContainer = if isVLM {
                try await VLMModelFactory.shared.loadContainer(from: url, using: #huggingFaceTokenizerLoader())
            } else {
                try await loadModelContainer(from: url, using: #huggingFaceTokenizerLoader())
            }
            if container.cacheCoordinator == nil {
                await container.enableCachingAsync()
            }
            let weightsSizeBytes = computeWeightsSizeBytes(at: url)
            return ModelEntry(
                container: container,
                weightsSizeBytes: weightsSizeBytes
            )
        }

        loadingTasks[name] = task

        do {
            let entry = try await task.value
            modelCache[name] = entry
            loadingTasks[name] = nil
            cachedConfig = nil
            lastUsedAt[name] = Date()
            scheduleIdleEviction(for: name)
            if let systemMax = GPU.maxRecommendedWorkingSetBytes() {
                Memory.cacheLimit = cacheLimitForLoad(weightsSizeBytes: entry.weightsSizeBytes, systemMax: systemMax)
            }
            return entry
        } catch {
            loadingTasks[name] = nil
            throw error
        }
    }

    private func prepareForModelSwitch(to name: String) async {
        let cached = modelCache.keys.filter { $0 != name }
        let overflow = cached.count - (maxCachedModels - 1)
        if overflow > 0 {
            let lruNames = cached
                .sorted { (lastUsedAt[$0] ?? .distantPast) < (lastUsedAt[$1] ?? .distantPast) }
                .prefix(overflow)
                .map(\.self)
            for modelName in lruNames {
                modelCache[modelName]?.container.cacheCoordinator?.clear()
                modelCache.removeValue(forKey: modelName)
                idleEvictionTasks[modelName]?.cancel()
                idleEvictionTasks.removeValue(forKey: modelName)
                lastUsedAt.removeValue(forKey: modelName)
            }
            cachedConfig = nil
            await metalGate.withAccess {
                Stream.gpu.synchronize()
                Memory.clearCache()
            }
        }
    }

    private func scheduleIdleEviction(for name: String) {
        idleEvictionTasks[name]?.cancel()
        idleEvictionTasks.removeValue(forKey: name)
        guard idleTimeoutSeconds > 0 else { return }
        let timeout = idleTimeoutSeconds
        let evictionTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout) * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            await evictIfIdle(name: name, timeoutSeconds: timeout)
        }
        idleEvictionTasks[name] = evictionTask
    }

    private func evictIfIdle(name: String, timeoutSeconds: Int) async {
        guard let lastUsed = lastUsedAt[name] else { return }
        let elapsed = Date().timeIntervalSince(lastUsed)
        guard elapsed >= Double(timeoutSeconds) else { return }
        modelCache[name]?.container.cacheCoordinator?.clear()
        modelCache.removeValue(forKey: name)
        lastUsedAt.removeValue(forKey: name)
        idleEvictionTasks.removeValue(forKey: name)
        cachedConfig = nil
        await metalGate.withAccess {
            Stream.gpu.synchronize()
            Memory.clearCache()
        }
    }

    private func totalWeightsBytes() -> Int64 {
        modelCache.values.reduce(Int64(0)) { $0 + $1.weightsSizeBytes }
    }

    private func makeGenerationTicketPlan(
        entry: ModelEntry,
        messages: [MLXLMCommon.Chat.Message],
        generation: GenerationParameters,
        promptTokenCount: Int
    ) -> GenerationTicketPlan {
        let hasVisionInput = messages.contains { !$0.images.isEmpty || !$0.videos.isEmpty }
        return GenerationTicketPlan(
            ticket: WiredMemoryIntegration.inferenceTicket(
                weightsBytes: entry.weightsSizeBytes,
                promptTokenCount: promptTokenCount,
                maxTokens: generation.maxTokens,
                hasVisionInput: hasVisionInput
            )
        )
    }

    private func getConfig() async -> RuntimeConfig {
        if let cachedConfig { return cachedConfig }
        let config = await RuntimeConfig.snapshot(
            modelWeightsBytes: totalWeightsBytes(),
            policy: kvCachePolicy,
            overrides: runtimeOverrides
        )
        cachedConfig = config
        return config
    }

    public func prefixCacheStats() async -> PrefixCacheStats {
        cacheStats
    }
}

#if DEBUG
    extension MLXGenerationBackend {
        // periphery:ignore
        func _testCachedModelNames() -> Set<String> {
            Set(modelCache.keys)
        }

        // periphery:ignore
        func _testActiveModelCount() -> Int {
            modelCache.count
        }

        // periphery:ignore
        func _testHasIdleEvictionTask(for name: String) -> Bool {
            idleEvictionTasks[name] != nil
        }

        // periphery:ignore
        func _testIdleTimeoutSeconds() -> Int {
            idleTimeoutSeconds
        }

        // periphery:ignore
        func _testRecordSessionCacheHit() {
            cacheStats.hits += 1
            cacheStats.sessionCacheHits += 1
        }

        // periphery:ignore
        func _testRecordSessionCacheMiss() {
            cacheStats.misses += 1
            cacheStats.sessionCacheMisses += 1
        }

        // periphery:ignore
        func _testRecordPrefixCacheHit() {
            cacheStats.hits += 1
            cacheStats.prefixCacheHits += 1
        }

        // periphery:ignore
        func _testRecordPrefixCacheMiss() {
            cacheStats.misses += 1
            cacheStats.prefixCacheMisses += 1
        }
    }
#endif
