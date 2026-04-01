import CoreImage
import CryptoKit
import Foundation
import MLX
import MLXLLM
@preconcurrency import MLXLMCommon
import MLXVLM
import OSLog
import LLMServerModels

private let backendLog = Logger(subsystem: "LLMServerPlus", category: "MLXGenerationBackend")

public actor MLXGenerationBackend: GenerationBackend {

    // MARK: - State

    private struct ModelEntry: Sendable {
        let name: String
        let container: ModelContainer
        let weightsSizeBytes: Int64
        let isVLM: Bool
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
    private var warmedPrefixHashes: Set<String> = []

    // MARK: - Init

    public init(
        cacheDirectory: URL? = nil,
        progressTracker: any InferenceProgress = InferenceProgressManager.shared,
        idleTimeoutSeconds: Int = 0,
        maxCachedModels: Int = 1
    ) {
        self.kvCacheStore = KVCacheStore(ssdCacheDir: cacheDirectory)
        self.progressTracker = progressTracker
        self.idleTimeoutSeconds = idleTimeoutSeconds
        self.maxCachedModels = maxCachedModels
    }

    // MARK: - GenerationBackend conformance

    nonisolated public func generate(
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
        Task {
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
        return stream
    }

    // MARK: - Actor-isolated generation

    private func runGeneration(
        requestId: String,
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        if Task.isCancelled { throw CancellationError() }

        let entry = try await loadContainer(modelPath: modelPath, name: modelName)
        let runtimeConfig = await getConfig()
        let systemContent = messages.first(where: { $0.role == "system" })?.textContent ?? ""
        let prefixHash = parameters.cacheHint ?? ModelRuntime.computePrefixHash(
            systemContent: systemContent,
            toolNames: tools.map { $0.function.name }
        )

        let existingCacheInfo: ([any KVCache]?, [Int]?) = {
            if let sessionId = parameters.sessionId {
                let cache = kvCacheStore.getCache(sessionId: sessionId, modelName: modelName)
                if cache.0 != nil {
                    backendLog.debug("kvcache hit session=\(sessionId, privacy: .public) model=\(modelName, privacy: .public)")
                    return cache
                } else {
                    backendLog.debug("kvcache miss session=\(sessionId, privacy: .public) model=\(modelName, privacy: .public)")
                }
            }
            return kvCacheStore.getPrefixCache(modelName: modelName, hash: prefixHash)
        }()

        if existingCacheInfo.0 == nil,
           !entry.isVLM,
           !kvCacheStore.hasPrefixCache(modelName: modelName, hash: prefixHash)
        {
            scheduleWarmupIfNeeded(
                entry: entry,
                modelName: modelName,
                systemContent: systemContent,
                tools: tools,
                toolChoice: toolChoice,
                hash: prefixHash,
                runtimeConfig: runtimeConfig
            )
        }

        // Pre-compute actor-isolated values before forming @Sendable closures
        let mlxMessages = ModelRuntime.mapOpenAIChatToMLX(messages)
        let toolsSpec = makeTokenizerTools(tools: tools, toolChoice: toolChoice)
        let stopSeqs = effectiveStopSequences(stopSequences, tools: tools)

        let buildChat: @Sendable () -> [MLXLMCommon.Chat.Message] = { mlxMessages }
        let buildTools: @Sendable () -> [[String: any Sendable]]? = { toolsSpec }
        nonisolated(unsafe) let existingCache = existingCacheInfo.0
        let cachedTokens = existingCacheInfo.1

        do {
            await progressTracker.prefillWillStart(tokenCount: 0)
            let (rawStream, tokenizer, cache, promptTokens, generationTask, snapshotCache, snapshotTokens) = try await MLXGenerationEngine.prepareAndGenerate(
                container: entry.container,
                buildChat: buildChat,
                buildToolsSpec: buildTools,
                generation: parameters,
                runtime: runtimeConfig,
                existingCache: existingCache,
                cachedTokens: cachedTokens
            )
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
                backendLog.debug("kvcache put session=\(sessionId, privacy: .public) model=\(modelName, privacy: .public) tokens=\(tokensToStore.count) offset=\(cacheOffset)")
                kvCacheStore.putCache(sessionId: sessionId, cache: cacheToStore, tokens: tokensToStore, modelName: modelName)
                kvCacheStore.ensureBudget(KVCacheStore.computeBudget(modelWeightsBytes: totalWeightsBytes()))
            }

            let events = StreamAccumulator.accumulate(
                events: rawStream,
                tokenizer: tokenizer,
                stopSequences: stopSeqs,
                tools: tools,
                generationTask: generationTask,
                progressTracker: progressTracker
            ).asAsyncThrowingStream()

            if existingCacheInfo.0 != nil {
                return wrapWithCacheInvalidation(
                    events,
                    sessionId: parameters.sessionId,
                    modelName: modelName,
                    prefixHash: prefixHash
                )
            }

            return events
        } catch {
            await progressTracker.prefillDidFinish()
            if existingCacheInfo.0 != nil {
                invalidateCaches(sessionId: parameters.sessionId, modelName: modelName, prefixHash: prefixHash)
                return try await runGeneration(
                    requestId: requestId,
                    modelPath: modelPath,
                    modelName: modelName,
                    messages: messages,
                    parameters: GenerationParameters(
                        temperature: parameters.temperature,
                        maxTokens: parameters.maxTokens,
                        topPOverride: parameters.topPOverride,
                        repetitionPenalty: parameters.repetitionPenalty,
                        sessionId: parameters.sessionId,
                        cacheHint: parameters.cacheHint,
                        priority: parameters.priority
                    ),
                    stopSequences: stopSequences,
                    tools: tools,
                    toolChoice: toolChoice
                )
            }
            throw error
        }
    }

    // MARK: - Duplicated private helpers (private in ModelRuntime, cannot call externally)

    private func makeTokenizerTools(
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> [[String: any Sendable]]? {
        guard !tools.isEmpty else { return nil }
        let filtered: [OpenAIModels.ToolDefinition]
        switch toolChoice {
        case .some(.none):
            return nil
        case .some(.function(let name)):
            filtered = tools.filter { $0.function.name == name }
        case .some(.auto):
            filtered = tools
        case nil:
            filtered = tools
        }
        guard !filtered.isEmpty else { return nil }
        return filtered.map { $0.tokenizerToolSpec() }
    }

    private func effectiveStopSequences(_ stopSequences: [String], tools: [OpenAIModels.ToolDefinition]) -> [String] {
        guard !tools.isEmpty else { return stopSequences }
        var sequences = stopSequences
        if !sequences.contains("</tool_call>") { sequences.append("</tool_call>") }
        if !sequences.contains("</function>") { sequences.append("</function>") }
        return sequences
    }

    // MARK: - Model loading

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
            let configuration = ModelConfiguration(directory: url)
            let isVLM = ModelRuntime.isVisionModel(at: url)
            let container: ModelContainer
            if isVLM {
                container = try await VLMModelFactory.shared.loadContainer(configuration: configuration)
            } else {
                container = try await loadModelContainer(configuration: configuration)
            }
            return ModelEntry(
                name: name,
                container: container,
                weightsSizeBytes: Self.computeWeightsSizeBytes(at: url),
                isVLM: isVLM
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
                Memory.cacheLimit = ModelRuntime.cacheLimitForLoad(weightsSizeBytes: entry.weightsSizeBytes, systemMax: systemMax)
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
                .map { $0 }
            for modelName in lruNames {
                kvCacheStore.invalidateModel(modelName)
                modelCache.removeValue(forKey: modelName)
                idleEvictionTasks[modelName]?.cancel()
                idleEvictionTasks.removeValue(forKey: modelName)
                lastUsedAt.removeValue(forKey: modelName)
            }
            cachedConfig = nil
            Stream.gpu.synchronize()
            Memory.clearCache()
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
            await self.evictIfIdle(name: name, timeoutSeconds: timeout)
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
        Stream.gpu.synchronize()
        Memory.clearCache()
    }

    private func totalWeightsBytes() -> Int64 {
        modelCache.values.reduce(Int64(0)) { $0 + $1.weightsSizeBytes }
    }

    private static func computeWeightsSizeBytes(at url: URL) -> Int64 {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator where fileURL.pathExtension.lowercased() == "safetensors" {
            if let attributes = try? fileManager.attributesOfItem(atPath: fileURL.path),
               let size = attributes[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }

    // MARK: - Config

    private func getConfig() async -> RuntimeConfig {
        if let cachedConfig { return cachedConfig }
        let config = await RuntimeConfig.snapshot(modelWeightsBytes: totalWeightsBytes())
        cachedConfig = config
        return config
    }

    // MARK: - Prefix cache warmup

    private func scheduleWarmupIfNeeded(
        entry: ModelEntry,
        modelName: String,
        systemContent: String,
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?,
        hash: String,
        runtimeConfig: RuntimeConfig
    ) {
        guard !warmedPrefixHashes.contains(hash) else { return }
        warmedPrefixHashes.insert(hash)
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
            .init(role: .user, content: "Hi", images: [], videos: []),
        ]
        let generation = GenerationParameters(temperature: 0, maxTokens: 1)
        // Pre-compute actor-isolated value before @Sendable closure
        let toolsSpec = makeTokenizerTools(tools: tools, toolChoice: toolChoice)

        do {
            let (stream, _, cache, promptTokens, generationTask, snapshotCache, snapshotTokens) = try await MLXGenerationEngine.prepareAndGenerate(
                container: entry.container,
                buildChat: { warmupMessages },
                buildToolsSpec: { toolsSpec },
                generation: generation,
                runtime: runtimeConfig,
                existingCache: nil,
                cachedTokens: nil
            )
            for await _ in stream {}
            _ = await generationTask.value

            let cacheToStore = snapshotCache ?? cache
            let tokensToStore = snapshotTokens ?? promptTokens

            guard cacheToStore.contains(where: { !($0 is ArraysCache) && $0.offset > 0 }) else {
                return
            }

            let arraysToEval = cacheToStore.flatMap(\.state)
            if !arraysToEval.isEmpty {
                await Task.yield()
                eval(arraysToEval)
            }

            kvCacheStore.putPrefixCache(cacheToStore, tokens: tokensToStore, modelName: modelName, hash: hash)
        } catch {
        }
    }

    // MARK: - Cache helpers

    private func invalidateCaches(sessionId: String?, modelName: String, prefixHash: String) {
        if let sessionId { kvCacheStore.invalidate(sessionId: sessionId) }
        kvCacheStore.invalidatePrefixCache(modelName: modelName, hash: prefixHash)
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
}

#if DEBUG
    extension MLXGenerationBackend {
        func _testCachedModelNames() -> Set<String> { Set(modelCache.keys) }
        func _testActiveModelCount() -> Int { modelCache.count }
        func _testHasIdleEvictionTask(for name: String) -> Bool { idleEvictionTasks[name] != nil }
        func _testIdleTimeoutSeconds() -> Int { idleTimeoutSeconds }
    }
#endif
