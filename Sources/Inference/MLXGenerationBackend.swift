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

// MLXGenerationBackend owns the model weight lifecycle: loading model containers
// from disk, LRU caching up to maxCachedModels, idle-timeout eviction, and all
// KV-cache management (session caches and prefix warmup/invalidation).
// It does not schedule requests or manage concurrency slots; those concerns
// belong to ModelRuntime.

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
    private var kvCacheStore: KVCacheStore
    private var cachedConfig: RuntimeConfig?
    private let progressTracker: any InferenceProgress
    private var lastUsedAt: [String: Date] = [:]
    private var idleEvictionTasks: [String: Task<Void, Never>] = [:]
    private let idleTimeoutSeconds: Int
    private let maxCachedModels: Int
    private let kvCachePolicy: KVCachePolicy
    private let runtimeOverrides: RuntimeConfig.Overrides
    private var warmedPrefixHashes: Set<String> = []
    private var cacheStats: PrefixCacheStats = .init()
    private let maxPrefixKeyTokens: Int
    private let metalGate: MetalGate

    public init(
        cacheDirectory: URL? = nil,
        progressTracker: any InferenceProgress = NullInferenceProgress(),
        diskCoordinator: CacheDiskCoordinator = CacheDiskCoordinator(),
        idleTimeoutSeconds: Int = 0,
        maxCachedModels: Int = 1,
        maxPrefixCachesPerModel: Int = 2,
        maxPrefixKeyTokens: Int = 512,
        kvCachePolicy: KVCachePolicy = .auto,
        runtimeOverrides: RuntimeConfig.Overrides = .init(),
        metalGate: MetalGate = MetalGate()
    ) {
        kvCacheStore = KVCacheStore(
            ssdCacheDir: cacheDirectory,
            diskCoordinator: diskCoordinator,
            maxPrefixCachesPerModel: maxPrefixCachesPerModel
        )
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
        kvCacheStore.invalidateModel(name)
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
            kvCacheStore.invalidateModel(modelName)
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
        kvCacheStore.invalidate(sessionId: id)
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

    // swiftlint:disable:next cyclomatic_complexity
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

        let sessionCacheInfo: ([any KVCache]?, [Int]?) = {
            if let sessionId = parameters.sessionId {
                let cache = kvCacheStore.getCache(sessionId: sessionId, modelName: modelName)
                if cache.0 != nil {
                    cacheStats.hits += 1
                    cacheStats.sessionCacheHits += 1
                    backendLog
                        .debug(
                            "kvcache hit session=\(sessionId, privacy: .public) model=\(modelName, privacy: .public)"
                        )
                    return cache
                } else {
                    cacheStats.misses += 1
                    cacheStats.sessionCacheMisses += 1
                    backendLog
                        .debug(
                            "kvcache miss session=\(sessionId, privacy: .public) model=\(modelName, privacy: .public)"
                        )
                }
            }
            return (nil, nil)
        }()

        let existingCacheInfo: ([any KVCache]?, [Int]?)
        if sessionCacheInfo.0 != nil {
            existingCacheInfo = sessionCacheInfo
        } else {
            let prefixCacheInfo = kvCacheStore.getPrefixCache(modelName: modelName, hash: extendedPrefixHash)
            if prefixCacheInfo.0 != nil {
                cacheStats.hits += 1
                cacheStats.prefixCacheHits += 1
                backendLog
                    .debug(
                        "prefix cache hit model=\(modelName, privacy: .public) hash=\(extendedPrefixHash, privacy: .public)"
                    )
            } else {
                cacheStats.misses += 1
                cacheStats.prefixCacheMisses += 1
                backendLog
                    .debug(
                        "prefix cache miss model=\(modelName, privacy: .public) hash=\(extendedPrefixHash, privacy: .public)"
                    )
            }
            existingCacheInfo = prefixCacheInfo
        }

        if sessionCacheInfo.0 != nil {
            backendLog
                .debug(
                    "reusing session cache session=\(parameters.sessionId ?? "", privacy: .public) model=\(modelName, privacy: .public)"
                )
        }

        if
            existingCacheInfo.0 == nil,
            !requestHasImages,
            prefixTokens.isEmpty,
            !kvCacheStore.hasPrefixCache(modelName: modelName, hash: extendedPrefixHash)
        {
            scheduleWarmupIfNeeded(
                entry: entry,
                modelName: modelName,
                systemContent: systemContent,
                tools: tools,
                toolChoice: toolChoice,
                hash: extendedPrefixHash,
                runtimeConfig: runtimeConfig
            )
        }

        let stopSeqs = effectiveStopSequences(stopSequences, tools: tools)

        nonisolated(unsafe) let existingCache = existingCacheInfo.0
        let cachedTokens = existingCacheInfo.1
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

        do {
            await progressTracker.prefillWillStart(tokenCount: 0)
            await metalGate.enter()
            let (
                rawStream,
                tokenizer,
                cache,
                promptTokens,
                generationTask,
                toolCallFormat,
                snapshotCache,
                snapshotTokens,
                cachedTokenCount
            ) = try await MLXGenerationEngine.prepareAndGenerate(
                container: entry.container,
                buildChat: buildChat,
                buildToolsSpec: buildTools,
                generation: parameters,
                runtime: runtimeConfig,
                existingCache: existingCache,
                cachedTokens: cachedTokens,
                draftContainer: draftEntry?.container,
                numDraftTokens: parameters.numDraftTokens,
                logprobChannel: logprobChannel,
                wiredMemoryTicket: ticketPlan.ticket,
                additionalContext: thinkingContext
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

            if let sessionId = parameters.sessionId {
                let cacheToStore = snapshotCache ?? KVCacheStore.deepCopyCache(cache)
                let tokensToStore = snapshotTokens ?? promptTokens
                let arraysToEval = cacheToStore.flatMap(\.state)
                if !arraysToEval.isEmpty {
                    await Task.yield()
                    eval(arraysToEval)
                }
                let cacheOffset = effectiveCacheOffset(cacheToStore)
                backendLog
                    .debug(
                        "kvcache put session=\(sessionId, privacy: .public) model=\(modelName, privacy: .public) tokens=\(tokensToStore.count) offset=\(cacheOffset)"
                    )
                kvCacheStore.putCache(
                    sessionId: sessionId,
                    cache: cacheToStore,
                    tokens: tokensToStore,
                    modelName: modelName
                )
                kvCacheStore.ensureBudget(KVCacheStore.computeBudget(modelWeightsBytes: totalWeightsBytes()))
            }

            if existingCacheInfo.0 == nil, !requestHasImages {
                let cacheToStore = snapshotCache ?? KVCacheStore.deepCopyCache(cache)
                let tokensToStore = snapshotTokens ?? promptTokens
                guard effectiveCacheOffset(cacheToStore) > 0 else {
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
                }
                let arraysToEval = cacheToStore.flatMap(\.state)
                if !arraysToEval.isEmpty {
                    await Task.yield()
                    eval(arraysToEval)
                }
                kvCacheStore.putPrefixCache(
                    cacheToStore,
                    tokens: tokensToStore,
                    modelName: modelName,
                    hash: extendedPrefixHash
                )
                warmedPrefixHashes.insert("\(modelName):\(extendedPrefixHash)")
                backendLog
                    .debug(
                        "prefix cache stored from request model=\(modelName, privacy: .public) hash=\(extendedPrefixHash, privacy: .public) tokens=\(tokensToStore.count)"
                    )
            }

            let preInjectedTag = detectedPreInjectedReasoningTag(
                promptTokens: promptTokens, tokenizer: tokenizer
            )
            let events = StreamAccumulator.accumulate(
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

            if existingCacheInfo.0 != nil {
                return wrapWithCacheInvalidation(
                    events,
                    sessionId: parameters.sessionId,
                    modelName: modelName,
                    prefixHash: extendedPrefixHash
                )
            }

            return events
        } catch {
            await metalGate.exit()
            await progressTracker.prefillDidFinish()
            if existingCacheInfo.0 != nil, !isRetry {
                invalidateCaches(sessionId: parameters.sessionId, modelName: modelName, prefixHash: extendedPrefixHash)
                return try await runGeneration(
                    requestId: requestId,
                    modelPath: modelPath,
                    modelName: modelName,
                    messages: messages,
                    parameters: GenerationParameters(
                        temperature: parameters.temperature,
                        maxTokens: parameters.maxTokens,
                        topPOverride: parameters.topPOverride,
                        topKOverride: parameters.topKOverride,
                        minPOverride: parameters.minPOverride,
                        repetitionPenalty: parameters.repetitionPenalty,
                        presencePenalty: parameters.presencePenalty,
                        frequencyPenalty: parameters.frequencyPenalty,
                        sessionId: parameters.sessionId,
                        cacheHint: parameters.cacheHint,
                        priority: parameters.priority,
                        draftModelId: parameters.draftModelId,
                        draftModelPath: parameters.draftModelPath,
                        numDraftTokens: parameters.numDraftTokens,
                        topLogprobs: parameters.topLogprobs
                    ),
                    stopSequences: stopSequences,
                    tools: tools,
                    toolChoice: toolChoice,
                    isRetry: true
                )
            }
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
                kvCacheStore.invalidateModel(modelName)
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
        kvCacheStore.invalidateModel(name)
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

    private func scheduleWarmupIfNeeded(
        entry: ModelEntry,
        modelName: String,
        systemContent: String,
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?,
        hash: String,
        runtimeConfig: RuntimeConfig
    ) {
        guard !warmedPrefixHashes.contains("\(modelName):\(hash)") else { return }
        warmedPrefixHashes.insert("\(modelName):\(hash)")
        cacheStats.warmups += 1
        backendLog
            .debug(
                "prefix warmup scheduled model=\(modelName, privacy: .public) hash=\(hash, privacy: .public)"
            )
        Task(priority: .background) {
            await buildPrefixCache(
                entry: entry,
                modelName: modelName,
                systemContent: systemContent,
                tools: tools,
                toolChoice: toolChoice,
                hash: hash,
                runtimeConfig: runtimeConfig
            )
        }
    }

    private func buildPrefixCache(
        entry: ModelEntry,
        modelName: String,
        systemContent: String,
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?,
        hash: String,
        runtimeConfig: RuntimeConfig
    ) async {
        let warmupMessages: [MLXLMCommon.Chat.Message] = [
            .init(role: .system, content: systemContent, images: [], videos: []),
            .init(role: .user, content: "Hi", images: [], videos: [])
        ]
        let generation = GenerationParameters(temperature: 0, maxTokens: 1)
        let toolsSpec = makeTokenizerTools(tools: tools, toolChoice: toolChoice)
        nonisolated(unsafe) let capturedWarmupMessages = warmupMessages
        let capturedToolsSpec = toolsSpec

        await metalGate.enter()
        do {
            let (
                stream,
                _,
                cache,
                promptTokens,
                generationTask,
                _,
                snapshotCache,
                snapshotTokens,
                _
            ) = try await MLXGenerationEngine.prepareAndGenerate(
                container: entry.container,
                buildChat: { capturedWarmupMessages },
                buildToolsSpec: { capturedToolsSpec },
                generation: generation,
                runtime: runtimeConfig,
                existingCache: [any KVCache]?.none,
                cachedTokens: [Int]?.none
            )
            for await _ in stream {}
            await generationTask.value

            let cacheToStore = snapshotCache ?? cache
            let tokensToStore = snapshotTokens ?? promptTokens

            guard effectiveCacheOffset(cacheToStore) > 0 else {
                await metalGate.exit()
                return
            }

            let arraysToEval = cacheToStore.flatMap(\.state)
            if !arraysToEval.isEmpty {
                await Task.yield()
                eval(arraysToEval)
            }

            kvCacheStore.putPrefixCache(cacheToStore, tokens: tokensToStore, modelName: modelName, hash: hash)
            backendLog
                .debug(
                    "prefix cache stored model=\(modelName, privacy: .public) hash=\(hash, privacy: .public) tokens=\(tokensToStore.count)"
                )
        } catch {}
        await metalGate.exit()
    }

    private func invalidateCaches(sessionId: String?, modelName: String, prefixHash: String) {
        if let sessionId { kvCacheStore.invalidate(sessionId: sessionId) }
        kvCacheStore.invalidatePrefixCache(modelName: modelName, hash: prefixHash)
        warmedPrefixHashes.remove("\(modelName):\(prefixHash)")
        cacheStats.invalidations += 1
        backendLog
            .debug(
                "prefix cache invalidated model=\(modelName, privacy: .public) hash=\(prefixHash, privacy: .public)"
            )
    }

    private func wrapWithCacheInvalidation(
        _ stream: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        sessionId: String?,
        modelName: String,
        prefixHash: String
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (wrapped, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let task = Task {
            do {
                for try await event in stream {
                    continuation.yield(event)
                }
                continuation.finish()
            } catch {
                invalidateCaches(sessionId: sessionId, modelName: modelName, prefixHash: prefixHash)
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { @Sendable _ in task.cancel() }
        return wrapped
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
