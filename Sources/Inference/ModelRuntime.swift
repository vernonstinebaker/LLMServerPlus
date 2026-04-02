import CoreImage
import CryptoKit
import Foundation
import MLX
import MLXLLM
@preconcurrency import MLXLMCommon
import MLXVLM
import OSLog
import LLMServerModels

public actor ModelRuntime {
    private struct SessionHolder: Sendable {
        let name: String
        let container: ModelContainer
        let weightsSizeBytes: Int64
        let isVLM: Bool
    }

    private struct PendingRequest: Sendable {
        let id: String
        let modelPath: String
        let modelName: String
        let messages: [OpenAIModels.ChatMessage]
        let parameters: GenerationParameters
        let stopSequences: [String]
        let tools: [OpenAIModels.ToolDefinition]
        let toolChoice: ToolChoiceOption?
        let continuation: CheckedContinuation<AsyncThrowingStream<ModelRuntimeEvent, Error>, Error>
        var priority: RequestPriority { parameters.priority }
    }

    private var modelCache: [String: SessionHolder] = [:]
    private var loadingTasks: [String: Task<SessionHolder, Error>] = [:]
    private var kvCacheStore: KVCacheStore
    private let progressTracker: any InferenceProgress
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
        maxConcurrentSlots: Int = 1,
        maxQueueDepth: Int = 10,
        idleTimeoutSeconds: Int = 0,
        maxCachedModels: Int = 1
    ) {
        self.kvCacheStore = KVCacheStore(ssdCacheDir: nil)
        self.progressTracker = InferenceProgressManager.shared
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
        var accumulated = ""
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
            case .tokens(let text):
                accumulated += text
            case .toolInvocation(let name, let argsJSON):
                throw ServiceToolInvocation(toolName: name, jsonArguments: argsJSON)
            }
        }

        return accumulated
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
        let events = try await scheduleGeneration(
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            parameters: generation,
            stopSequences: stopSequences,
            tools: tools,
            toolChoice: toolChoice
        )

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in events {
                        switch event {
                        case .tokens(let text):
                            if !text.isEmpty {
                                continuation.yield(text)
                            }
                        case .toolInvocation(let name, let argsJSON):
                            continuation.yield(StreamingToolHint.encode(name))
                            continuation.yield(StreamingToolHint.encodeArgs(argsJSON))
                            continuation.finish(throwing: ServiceToolInvocation(toolName: name, jsonArguments: argsJSON))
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
        min(Int(weightsSizeBytes), systemMax)
    }

    public static func isVisionModel(at modelURL: URL) -> Bool {
        let configURL = modelURL.appendingPathComponent("config.json")
        guard let data = try? Data(contentsOf: configURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }

        if object["vision_config"] != nil || object["image_token_id"] != nil || object["video_token_id"] != nil {
            return true
        }

        if let architectures = object["architectures"] as? [String] {
            return architectures.contains { architecture in
                architecture.localizedCaseInsensitiveContains("conditionalgeneration")
                    || architecture.localizedCaseInsensitiveContains("vision")
                    || architecture.localizedCaseInsensitiveContains("vlm")
            }
        }

        return false
    }

    public static func computePrefixHash(systemContent: String, toolNames: [String]) -> String {
        let tools = toolNames.sorted().joined(separator: "\0")
        let combined = systemContent + "\0" + tools
        let digest = SHA256.hash(data: Data(combined.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    func prepareForModelSwitch(to name: String) async {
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
            Stream.gpu.synchronize()
            Memory.clearCache()
        }
    }

    // MARK: - Scheduler path (GenerationBackend)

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

        return try await withCheckedThrowingContinuation { continuation in
            let requestId = UUID().uuidString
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
            let insertIndex = pendingRequests.lastIndex(where: { $0.priority >= newRequest.priority }) .map { $0 + 1 } ?? 0
            pendingRequests.insert(newRequest, at: insertIndex)
        }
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
        activeSlots[requestId] = GenerationSlot(id: requestId, task: slotTask)
        pending.continuation.resume(returning: forwardedStream)
    }

    // MARK: - Model loading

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
            let configuration = ModelConfiguration(directory: url)
            let isVLM = Self.isVisionModel(at: url)
            let container: ModelContainer
            if isVLM {
                container = try await VLMModelFactory.shared.loadContainer(configuration: configuration)
            } else {
                container = try await loadModelContainer(configuration: configuration)
            }
            return SessionHolder(
                name: name,
                container: container,
                weightsSizeBytes: Self.computeWeightsSizeBytes(at: url),
                isVLM: isVLM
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
                Memory.cacheLimit = Self.cacheLimitForLoad(weightsSizeBytes: holder.weightsSizeBytes, systemMax: systemMax)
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
        if activeModelName == name {
            activeModelName = nil
        }
        Stream.gpu.synchronize()
        Memory.clearCache()
    }

    private static func computeWeightsSizeBytes(at url: URL) -> Int64 {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator where fileURL.pathExtension.lowercased() == "safetensors" {
            if let attributes = try? fileManager.attributesOfItem(atPath: fileURL.path),
               let size = attributes[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }

    static func mapOpenAIChatToMLX(_ messages: [OpenAIModels.ChatMessage]) -> [MLXLMCommon.Chat.Message] {
        messages.map { message in
            let content = serializedPromptContent(for: message)
            switch message.role {
            case "system":
                return MLXLMCommon.Chat.Message(
                    role: .system,
                    content: content,
                    images: extractImageSources(from: message),
                    videos: []
                )
            case "assistant":
                return MLXLMCommon.Chat.Message(
                    role: .assistant,
                    content: content,
                    images: extractImageSources(from: message),
                    videos: []
                )
            case "tool":
                return MLXLMCommon.Chat.Message(
                    role: .tool,
                    content: content,
                    images: extractImageSources(from: message),
                    videos: []
                )
            default:
                return MLXLMCommon.Chat.Message(
                    role: .user,
                    content: content,
                    images: extractImageSources(from: message),
                    videos: []
                )
            }
        }
    }

    private static func serializedPromptContent(for message: OpenAIModels.ChatMessage) -> String {
        var segments: [String] = []

        if let name = message.name, !name.isEmpty {
            segments.append("<name>\(name)</name>")
        }

        let text = message.textContent
        if !text.isEmpty {
            segments.append(text)
        }

        if let toolCalls = message.toolCalls, !toolCalls.isEmpty {
            let payload = toolCalls.map { call in
                [
                    "id": call.id,
                    "type": call.type,
                    "name": call.function.name,
                    "arguments": call.function.arguments,
                ]
            }
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
               let json = String(data: data, encoding: .utf8)
            {
                segments.append("<tool_calls>\(json)</tool_calls>")
            }
        }

        if let toolCallId = message.toolCallId, !toolCallId.isEmpty {
            segments.append("<tool_call_id>\(toolCallId)</tool_call_id>")
        }

        return segments.joined(separator: "\n")
    }

    private static func extractImageSources(from message: OpenAIModels.ChatMessage) -> [MLXLMCommon.UserInput.Image] {
        guard !message.imageURLs.isEmpty else {
            return []
        }

        var sources: [MLXLMCommon.UserInput.Image] = []
        for urlString in message.imageURLs {
            if urlString.hasPrefix("data:image/"),
               let comma = urlString.firstIndex(of: ",")
            {
                let base64String = String(urlString[urlString.index(after: comma)...])
                if let imageData = Data(base64Encoded: base64String),
                   let image = CIImage(data: imageData) {
                    sources.append(.ciImage(image))
                }
            } else if let url = URL(string: urlString) {
                sources.append(.url(url))
            }
        }
        return sources
    }
}

extension ModelRuntime: ModelRuntimeServing {
    public func pendingQueueDepth() async -> Int {
        pendingRequests.count
    }

    public func activeSlotCount() async -> Int {
        activeSlots.count
    }
}

#if DEBUG
    extension ModelRuntime {
        func _testEphemeralSessionIds() -> [String: String] { ephemeralSessionIds }
        func _testKVCacheHasSession(id: String) -> Bool { kvCacheStore._testHasSession(id: id) }
        func _testKVCachePutSized(sessionId: String, modelName: String, sizeBytes: Int) {
            kvCacheStore._testPutSized(sessionId: sessionId, modelName: modelName, sizeBytes: sizeBytes)
        }
        func _testCachedModelNames() -> Set<String> { Set(modelCache.keys) }
        func _testLastUsedAt(for name: String) -> Date? { lastUsedAt[name] }
        func _testHasIdleEvictionTask(for name: String) -> Bool { idleEvictionTasks[name] != nil }
        func _testIdleTimeoutSeconds() -> Int { idleTimeoutSeconds }
        func _testMaxCachedModels() -> Int { maxCachedModels }
    }
#endif
