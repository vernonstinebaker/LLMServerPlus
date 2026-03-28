import CoreImage
import CryptoKit
import Foundation
import MLX
import MLXLLM
@preconcurrency import MLXLMCommon
import MLXVLM
import LLMServerModels

public actor ModelRuntime {
    private struct SessionHolder: Sendable {
        let name: String
        let container: ModelContainer
        let weightsSizeBytes: Int64
        let isVLM: Bool
    }

    private var modelCache: [String: SessionHolder] = [:]
    private var loadingTasks: [String: Task<SessionHolder, Error>] = [:]
    private var kvCacheStore: KVCacheStore
    private var cachedConfig: RuntimeConfig?
    private var activeGenerationTask: Task<Void, Never>?
    private let progressTracker: any InferenceProgress
    private var activeModelName: String?

    public init(cacheDirectory: URL? = nil, progressTracker: any InferenceProgress = InferenceProgressManager.shared) {
        self.kvCacheStore = KVCacheStore(ssdCacheDir: cacheDirectory)
        self.progressTracker = progressTracker
    }

    public func unloadModel(name: String) async {
        await cancelActiveGeneration()
        kvCacheStore.invalidateModel(name)
        modelCache.removeValue(forKey: name)
        loadingTasks[name]?.cancel()
        loadingTasks.removeValue(forKey: name)
        if activeModelName == name {
            activeModelName = nil
        }
        cachedConfig = nil
        Stream.gpu.synchronize()
        Memory.clearCache()
    }

    public func unloadAllModels(except name: String? = nil) async {
        await cancelActiveGeneration()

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

        cachedConfig = nil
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
        let events = try await generateEventStream(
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
        let events = try await generateEventStream(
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

    public func prepareForModelSwitch(to name: String) async {
        if activeModelName != name {
            await unloadAllModels(except: name)
        }
    }

    private func cancelActiveGeneration() async {
        activeGenerationTask?.cancel()
        _ = await activeGenerationTask?.value
        activeGenerationTask = nil
    }

    private func generateEventStream(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        _ = await activeGenerationTask?.value
        if Task.isCancelled {
            throw CancellationError()
        }

        let holder = try await loadContainer(modelPath: modelPath, name: modelName)
        let runtimeConfig = await getConfig()
        let systemContent = messages.first(where: { $0.role == "system" })?.textContent ?? ""
        let prefixHash = parameters.cacheHint ?? Self.computePrefixHash(
            systemContent: systemContent,
            toolNames: tools.map { $0.function.name }
        )

        if parameters.sessionId == nil,
           !holder.isVLM,
           !kvCacheStore.hasPrefixCache(modelName: modelName, hash: prefixHash)
        {
            Task {
                await self.buildPrefixCache(
                    holder: holder,
                    modelName: modelName,
                    systemContent: systemContent,
                    tools: tools,
                    toolChoice: toolChoice,
                    hash: prefixHash,
                    runtimeConfig: runtimeConfig,
                    background: true
                )
            }
        }

        let existingCacheInfo: ([any KVCache]?, [Int]?) = {
            if let sessionId = parameters.sessionId {
                let cache = kvCacheStore.getCache(sessionId: sessionId, modelName: modelName)
                if cache.0 != nil {
                    return cache
                }
            }
            return kvCacheStore.getPrefixCache(modelName: modelName, hash: prefixHash)
        }()

        let buildChat: @Sendable () -> [MLXLMCommon.Chat.Message] = {
            Self.mapOpenAIChatToMLX(messages)
        }
        let buildTools: @Sendable () -> [[String: any Sendable]]? = {
            Self.makeTokenizerTools(tools: tools, toolChoice: toolChoice)
        }
        nonisolated(unsafe) let existingCache = existingCacheInfo.0
        let cachedTokens = existingCacheInfo.1

        do {
            await progressTracker.prefillWillStart(tokenCount: 0)
            let (rawStream, tokenizer, cache, promptTokens, generationTask) = try await MLXGenerationEngine.prepareAndGenerate(
                container: holder.container,
                buildChat: buildChat,
                buildToolsSpec: buildTools,
                generation: parameters,
                runtime: runtimeConfig,
                existingCache: existingCache,
                cachedTokens: cachedTokens
            )
            await progressTracker.prefillWillStart(tokenCount: promptTokens.count)
            activeGenerationTask = generationTask
            nonisolated(unsafe) var generatedTokenIDs: [Int] = []

            let events = StreamAccumulator.accumulate(
                events: rawStream,
                tokenizer: tokenizer,
                stopSequences: effectiveStopSequences(stopSequences, tools: tools),
                tools: tools,
                generationTask: generationTask,
                onGeneratedTokenIds: { ids in generatedTokenIDs = ids },
                progressTracker: progressTracker
            ).asAsyncThrowingStream()

            let withStore = wrapWithCacheStore(
                events,
                sessionId: parameters.sessionId,
                cache: cache,
                promptTokens: promptTokens,
                generatedTokenIDs: { generatedTokenIDs },
                prefixHash: prefixHash,
                modelName: modelName
            )

            if existingCacheInfo.0 != nil {
                return wrapWithCacheInvalidation(
                    withStore,
                    sessionId: parameters.sessionId,
                    modelName: modelName,
                    prefixHash: prefixHash
                )
            }

            return withStore
        } catch {
            await progressTracker.prefillDidFinish()
            if existingCacheInfo.0 != nil {
                invalidateCaches(sessionId: parameters.sessionId, modelName: modelName, prefixHash: prefixHash)
                return try await generateEventStream(
                    modelPath: modelPath,
                    modelName: modelName,
                    messages: messages,
                    parameters: GenerationParameters(
                        temperature: parameters.temperature,
                        maxTokens: parameters.maxTokens,
                        topPOverride: parameters.topPOverride,
                        repetitionPenalty: parameters.repetitionPenalty,
                        sessionId: parameters.sessionId,
                        cacheHint: parameters.cacheHint
                    ),
                    stopSequences: stopSequences,
                    tools: tools,
                    toolChoice: toolChoice
                )
            }
            throw error
        }
    }

    private func wrapWithCacheStore(
        _ stream: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        sessionId: String?,
        cache: [any KVCache],
        promptTokens: [Int],
        generatedTokenIDs: @escaping @Sendable () -> [Int],
        prefixHash: String,
        modelName: String
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        guard let sessionId else {
            return stream
        }

        let (wrapped, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let task = Task {
            do {
                for try await event in stream {
                    continuation.yield(event)
                }
                let fullTokens = promptTokens + generatedTokenIDs()
                kvCacheStore.putCache(sessionId: sessionId, cache: cache, tokens: fullTokens, modelName: modelName)
                kvCacheStore.ensureBudget(KVCacheStore.computeBudget(modelWeightsBytes: totalWeightsBytes()))
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }

        continuation.onTermination = { @Sendable _ in
            task.cancel()
        }
        return wrapped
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

        continuation.onTermination = { @Sendable _ in
            task.cancel()
        }
        return wrapped
    }

    private func invalidateCaches(sessionId: String?, modelName: String, prefixHash: String) {
        if let sessionId {
            kvCacheStore.invalidate(sessionId: sessionId)
        }
        kvCacheStore.invalidatePrefixCache(modelName: modelName, hash: prefixHash)
    }

    private func buildPrefixCache(
        holder: SessionHolder,
        modelName: String,
        systemContent: String,
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?,
        hash: String,
        runtimeConfig: RuntimeConfig,
        background: Bool = false
    ) async {
        let messages: [MLXLMCommon.Chat.Message] = [
            .init(role: .system, content: systemContent, images: [], videos: []),
            .init(role: .user, content: "Hi", images: [], videos: []),
        ]

        let generation = GenerationParameters(temperature: 0, maxTokens: 1)

        do {
            let (stream, _, cache, promptTokens, generationTask) = try await MLXGenerationEngine.prepareAndGenerate(
                container: holder.container,
                buildChat: { messages },
                buildToolsSpec: { Self.makeTokenizerTools(tools: tools, toolChoice: toolChoice) },
                generation: generation,
                runtime: runtimeConfig,
                existingCache: nil,
                cachedTokens: nil
            )

            if !background {
                activeGenerationTask = generationTask
            }
            for await _ in stream {}
            _ = await generationTask.value

            guard cache.contains(where: { !($0 is ArraysCache) && $0.offset > 0 }) else {
                return
            }

            let arraysToEval = cache.flatMap(\.state)
            if !arraysToEval.isEmpty {
                eval(arraysToEval)
            }

            kvCacheStore.putPrefixCache(cache, tokens: promptTokens, modelName: modelName, hash: hash)
        } catch {
        }
    }

    private func effectiveStopSequences(_ stopSequences: [String], tools: [OpenAIModels.ToolDefinition]) -> [String] {
        guard !tools.isEmpty else {
            return stopSequences
        }

        var sequences = stopSequences
        if !sequences.contains("</tool_call>") {
            sequences.append("</tool_call>")
        }
        if !sequences.contains("</function>") {
            sequences.append("</function>")
        }
        return sequences
    }

    private func loadContainer(modelPath: String, name: String) async throws -> SessionHolder {
        await prepareForModelSwitch(to: name)

        if let existing = modelCache[name] {
            activeModelName = name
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
            cachedConfig = nil
            return holder
        } catch {
            loadingTasks[name] = nil
            throw error
        }
    }

    private func getConfig() async -> RuntimeConfig {
        if let cachedConfig {
            return cachedConfig
        }

        let config = await RuntimeConfig.snapshot(modelWeightsBytes: totalWeightsBytes())
        cachedConfig = config
        return config
    }

    private func totalWeightsBytes() -> Int64 {
        modelCache.values.reduce(Int64(0)) { $0 + $1.weightsSizeBytes }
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

    private static func makeTokenizerTools(
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> [[String: any Sendable]]? {
        guard !tools.isEmpty else {
            return nil
        }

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

        guard !filtered.isEmpty else {
            return nil
        }

        return filtered.map { $0.tokenizerToolSpec() }
    }

    public static func mapOpenAIChatToMLX(_ messages: [OpenAIModels.ChatMessage]) -> [MLXLMCommon.Chat.Message] {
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

extension ModelRuntime: ModelRuntimeServing {}
