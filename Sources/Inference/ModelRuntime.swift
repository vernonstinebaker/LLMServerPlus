import CoreImage
import CryptoKit
import Foundation
import LLMServerModels
import MLX
import MLXLLM
@preconcurrency import MLXLMCommon
import MLXVLM
import OSLog
import Tokenizers

public actor ModelRuntime {
    private struct SessionHolder {
        let weightsSizeBytes: Int64
    }

    private struct PendingRequest {
        let id: String
        let modelPath: String
        let modelName: String
        let messages: [OpenAIModels.ChatMessage]
        let parameters: GenerationParameters
        let stopSequences: [String]
        let tools: [OpenAIModels.ToolDefinition]
        let toolChoice: ToolChoiceOption?
        let continuation: CheckedContinuation<AsyncThrowingStream<ModelRuntimeEvent, Error>, Error>
        var priority: RequestPriority {
            parameters.priority
        }
    }

    private var modelCache: [String: SessionHolder] = [:]
    private var loadingTasks: [String: Task<SessionHolder, Error>] = [:]
    private var kvCacheStore: KVCacheStore
    private let _progressTracker: any InferenceProgress
    private var activeModelName: String?
    private var lastUsedAt: [String: Date] = [:]
    private var idleEvictionTasks: [String: Task<Void, Never>] = [:]
    private let idleTimeoutSeconds: Int
    private let maxCachedModels: Int

    private let generationBackend: any GenerationBackend
    private let maxConcurrentSlots: Int
    private let maxQueueDepth: Int
    private var activeSlots: [String: GenerationSlot] = [:]
    private var pendingRequests: [PendingRequest] = []
    private var ephemeralSessionIds: [String: String] = [:]

    public init(
        generationBackend: some GenerationBackend,
        progressTracker: any InferenceProgress = NullInferenceProgress(),
        maxConcurrentSlots: Int = 1,
        maxQueueDepth: Int = 10,
        idleTimeoutSeconds: Int = 0,
        maxCachedModels: Int = 1
    ) {
        kvCacheStore = KVCacheStore(ssdCacheDir: nil)
        _progressTracker = progressTracker
        self.generationBackend = generationBackend
        self.maxConcurrentSlots = maxConcurrentSlots
        self.maxQueueDepth = maxQueueDepth
        self.idleTimeoutSeconds = idleTimeoutSeconds
        self.maxCachedModels = maxCachedModels
    }

    public func unloadModel(name: String) async {
        idleEvictionTasks[name]?.cancel()
        idleEvictionTasks.removeValue(forKey: name)
        lastUsedAt.removeValue(forKey: name)
        await cancelAllGenerations()
        kvCacheStore.invalidateModel(name)
        modelCache.removeValue(forKey: name)
        loadingTasks[name]?.cancel()
        loadingTasks.removeValue(forKey: name)
        if activeModelName == name {
            activeModelName = nil
        }
        Stream.gpu.synchronize()
        Memory.clearCache()
    }

    public func unloadAllModels(except name: String? = nil) async {
        for modelName in idleEvictionTasks.keys where modelName != name {
            idleEvictionTasks[modelName]?.cancel()
            idleEvictionTasks.removeValue(forKey: modelName)
            lastUsedAt.removeValue(forKey: modelName)
        }
        await cancelAllGenerations()

        for modelName in modelCache.keys where modelName != name {
            kvCacheStore.invalidateModel(modelName)
            modelCache.removeValue(forKey: modelName)
        }

        for (modelName, task) in loadingTasks where modelName != name {
            task.cancel()
            loadingTasks.removeValue(forKey: modelName)
        }

        if activeModelName != name {
            activeModelName = name
        }

        Stream.gpu.synchronize()
        Memory.clearCache()
    }

    public func respondWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition] = [],
        toolChoice: ToolChoiceOption? = nil
    ) async throws -> String {
        let result = try await respondWithToolsAndUsage(
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            generation: generation,
            stopSequences: stopSequences,
            tools: tools,
            toolChoice: toolChoice
        )
        return result.text
    }

    public func respondWithToolsAndUsage(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition] = [],
        toolChoice: ToolChoiceOption? = nil
    ) async throws -> UsageResult {
        var accumulated = ""
        var promptTokens = 0
        var completionTokens = 0
        let events = try await scheduleGeneration(
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            parameters: generation,
            stopSequences: stopSequences,
            tools: tools,
            toolChoice: toolChoice
        )

        for try await event in events {
            switch event {
            case let .tokens(text):
                accumulated += text
            case .reasoning:
                break
            case let .usage(p, c):
                promptTokens = p
                completionTokens = c
            case let .toolInvocation(name, argsJSON):
                throw ServiceToolInvocation(toolName: name, jsonArguments: argsJSON)
            }
        }

        return UsageResult(text: accumulated, promptTokens: promptTokens, completionTokens: completionTokens)
    }

    public func streamEventsWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition] = [],
        toolChoice: ToolChoiceOption? = nil
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        try await scheduleGeneration(
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            parameters: generation,
            stopSequences: stopSequences,
            tools: tools,
            toolChoice: toolChoice
        )
    }

    public func streamWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition] = [],
        toolChoice: ToolChoiceOption? = nil
    ) async throws -> AsyncThrowingStream<String, Error> {
        let events = try await streamEventsWithTools(
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            generation: generation,
            stopSequences: stopSequences,
            tools: tools,
            toolChoice: toolChoice
        )

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in events {
                        switch event {
                        case let .tokens(text):
                            if !text.isEmpty {
                                continuation.yield(text)
                            }
                        case .reasoning:
                            break
                        case .usage:
                            break
                        case let .toolInvocation(name, argsJSON):
                            continuation.yield(StreamingToolHint.encode(name))
                            continuation.yield(StreamingToolHint.encodeArgs(argsJSON))
                            continuation.finish(throwing: ServiceToolInvocation(
                                toolName: name,
                                jsonArguments: argsJSON
                            ))
                            return
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    public func loadModel(at path: String, name: String) async throws {
        _ = try await loadContainer(modelPath: path, name: name)
    }

    public static func cacheLimitForLoad(weightsSizeBytes: Int64, systemMax: Int) -> Int {
        Inference.cacheLimitForLoad(weightsSizeBytes: weightsSizeBytes, systemMax: systemMax)
    }

    public static func isVisionModel(at modelURL: URL) -> Bool {
        Inference.isVisionModel(at: modelURL)
    }

    public static func computePrefixHash(systemContent: String, toolNames: [String]) -> String {
        Inference.computePrefixHash(systemContent: systemContent, toolNames: toolNames)
    }

    static func mapOpenAIChatToMLX(_ messages: [OpenAIModels.ChatMessage]) -> [MLXLMCommon.Chat.Message] {
        Inference.mapOpenAIChatToMLX(messages)
    }

    func prepareForModelSwitch(to name: String) async {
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
            Stream.gpu.synchronize()
            Memory.clearCache()
        }
    }

    private func scheduleGeneration(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        if Task.isCancelled { throw CancellationError() }

        if activeSlots.count < maxConcurrentSlots {
            return try await withCheckedThrowingContinuation { continuation in
                let requestId = UUID().uuidString
                let pending = PendingRequest(
                    id: requestId,
                    modelPath: modelPath,
                    modelName: modelName,
                    messages: messages,
                    parameters: parameters,
                    stopSequences: stopSequences,
                    tools: tools,
                    toolChoice: toolChoice,
                    continuation: continuation
                )
                dispatchSlot(pending: pending)
            }
        }

        guard pendingRequests.count < maxQueueDepth else {
            throw SchedulerError.queueFull
        }

        let requestId = UUID().uuidString
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let newRequest = PendingRequest(
                    id: requestId,
                    modelPath: modelPath,
                    modelName: modelName,
                    messages: messages,
                    parameters: parameters,
                    stopSequences: stopSequences,
                    tools: tools,
                    toolChoice: toolChoice,
                    continuation: continuation
                )
                let insertIndex = pendingRequests.lastIndex(where: { $0.priority >= newRequest.priority })
                    .map { $0 + 1 } ?? 0
                pendingRequests.insert(newRequest, at: insertIndex)
            }
        } onCancel: { [weak self] in
            Task { [weak self] in await self?.cancelPendingRequest(id: requestId) }
        }
    }

    private func cancelPendingRequest(id: String) {
        guard let index = pendingRequests.firstIndex(where: { $0.id == id }) else { return }
        let pending = pendingRequests.remove(at: index)
        pending.continuation.resume(throwing: CancellationError())
    }

    public func cancelAllGenerations() async {
        for slot in activeSlots.values {
            slot.task.cancel()
        }
        activeSlots.removeAll()

        for (_, ephemeralId) in ephemeralSessionIds {
            kvCacheStore.invalidate(sessionId: ephemeralId)
        }
        ephemeralSessionIds.removeAll()

        for pending in pendingRequests {
            pending.continuation.resume(throwing: CancellationError())
        }
        pendingRequests.removeAll()
    }

    public func activeSlotCount() -> Int {
        activeSlots.count
    }

    public func pendingQueueDepth() -> Int {
        pendingRequests.count
    }

    private func slotDidFinish(id: String) {
        activeSlots.removeValue(forKey: id)
        if let ephemeralId = ephemeralSessionIds.removeValue(forKey: id) {
            kvCacheStore.invalidate(sessionId: ephemeralId)
        }
        promoteNextPending()
    }

    private func promoteNextPending() {
        guard !pendingRequests.isEmpty, activeSlots.count < maxConcurrentSlots else { return }
        let pending = pendingRequests.removeFirst()
        dispatchSlot(pending: pending)
    }

    private func dispatchSlot(pending: PendingRequest) {
        let requestId = pending.id
        let (forwardedStream, forwardContinuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()

        let effectiveParameters: GenerationParameters
        if pending.parameters.sessionId == nil {
            let ephemeralId = UUID().uuidString
            ephemeralSessionIds[requestId] = ephemeralId
            effectiveParameters = GenerationParameters(
                temperature: pending.parameters.temperature,
                maxTokens: pending.parameters.maxTokens,
                topPOverride: pending.parameters.topPOverride,
                repetitionPenalty: pending.parameters.repetitionPenalty,
                sessionId: ephemeralId,
                cacheHint: pending.parameters.cacheHint,
                priority: pending.parameters.priority
            )
        } else {
            effectiveParameters = pending.parameters
        }

        let slotTask = Task {
            do {
                let source = generationBackend.generate(
                    requestId: requestId,
                    modelPath: pending.modelPath,
                    modelName: pending.modelName,
                    messages: pending.messages,
                    parameters: effectiveParameters,
                    stopSequences: pending.stopSequences,
                    tools: pending.tools,
                    toolChoice: pending.toolChoice
                )
                for try await event in source {
                    forwardContinuation.yield(event)
                }
                forwardContinuation.finish()
            } catch {
                forwardContinuation.finish(throwing: error)
            }
            let actor = self
            await actor.slotDidFinish(id: requestId)
        }

        forwardContinuation.onTermination = { @Sendable _ in slotTask.cancel() }
        activeSlots[requestId] = GenerationSlot(task: slotTask)
        pending.continuation.resume(returning: forwardedStream)
    }

    private func loadContainer(modelPath: String, name: String) async throws -> SessionHolder {
        await prepareForModelSwitch(to: name)

        if let existing = modelCache[name] {
            activeModelName = name
            lastUsedAt[name] = Date()
            scheduleIdleEviction(for: name)
            return existing
        }

        if let loadingTask = loadingTasks[name] {
            return try await loadingTask.value
        }

        let task = Task<SessionHolder, Error> {
            let url = URL(fileURLWithPath: modelPath)
            let isVLM = Self.isVisionModel(at: url)
            if isVLM {
                _ = try await VLMModelFactory.shared.loadContainer(from: url, using: HuggingFaceTokenizerLoader())
            } else {
                _ = try await loadModelContainer(from: url, using: HuggingFaceTokenizerLoader())
            }
            return SessionHolder(
                weightsSizeBytes: computeWeightsSizeBytes(at: url)
            )
        }

        loadingTasks[name] = task

        do {
            let holder = try await task.value
            modelCache[name] = holder
            loadingTasks[name] = nil
            activeModelName = name
            lastUsedAt[name] = Date()
            scheduleIdleEviction(for: name)
            if let systemMax = GPU.maxRecommendedWorkingSetBytes() {
                Memory.cacheLimit = Self.cacheLimitForLoad(
                    weightsSizeBytes: holder.weightsSizeBytes,
                    systemMax: systemMax
                )
            }
            return holder
        } catch {
            loadingTasks[name] = nil
            throw error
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
        if activeModelName == name {
            activeModelName = nil
        }
        Stream.gpu.synchronize()
        Memory.clearCache()
    }
}

extension ModelRuntime: ModelRuntimeServing {
    public func pendingQueueDepth() async -> Int {
        pendingRequests.count
    }

    public func activeSlotCount() async -> Int {
        activeSlots.count
    }

    public func queueCapacity() async -> Int {
        maxQueueDepth
    }

    public func slotCapacity() async -> Int {
        maxConcurrentSlots
    }
}

#if DEBUG
    extension ModelRuntime {
        func _testEphemeralSessionIds() -> [String: String] {
            ephemeralSessionIds
        }

        func _testKVCacheHasSession(id: String) -> Bool {
            kvCacheStore._testHasSession(id: id)
        }

        func _testKVCachePutSized(sessionId: String, modelName: String, sizeBytes: Int) {
            kvCacheStore._testPutSized(sessionId: sessionId, modelName: modelName, sizeBytes: sizeBytes)
        }

        func _testCachedModelNames() -> Set<String> {
            Set(modelCache.keys)
        }

        func _testLastUsedAt(for name: String) -> Date? {
            lastUsedAt[name]
        }

        func _testHasIdleEvictionTask(for name: String) -> Bool {
            idleEvictionTasks[name] != nil
        }

        func _testIdleTimeoutSeconds() -> Int {
            idleTimeoutSeconds
        }

        func _testMaxCachedModels() -> Int {
            maxCachedModels
        }
    }
#endif
