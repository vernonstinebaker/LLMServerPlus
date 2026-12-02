import Foundation
import HuggingFace
import LLMServerModels
import MLX
import MLXHuggingFace
import MLXLLM
@preconcurrency import MLXLMCommon
import MLXVLM
import Tokenizers

public actor MLXGenerationBackend: GenerationBackend {
    /// Product decision: an undeclared call is delivered to the client as a
    /// structured tool call; the library default stays reject-undeclared.
    /// The contract test pins this; see `ToolCallPolicyContractTests`.
    static let generationToolCallPolicy = ToolCallPolicy(authorization: .surfaceToClient)

    public nonisolated let identifier: GenerationBackendIdentifier = .mlx
    public nonisolated let streamMode: MLXStreamMode
    private let maxPromptTokens: Int?
    private let residencyBudget: ModelResidencyBudget?

    enum BackendError: LocalizedError {
        case promptExceedsKVCacheLimit(tokenCount: Int, limit: Int)

        var errorDescription: String? {
            switch self {
            case let .promptExceedsKVCacheLimit(tokenCount, limit):
                "prompt has \(tokenCount) tokens but the configured local KV cache limit is \(limit); compact the conversation or raise the local cache limit"
            }
        }
    }

    static func validatePromptTokenCount(_ tokenCount: Int, maxKVSize: Int?, maxPromptTokens: Int? = nil) throws {
        if let maxPromptTokens, tokenCount > maxPromptTokens {
            throw SchedulerError.promptTooLong(tokenCount: tokenCount, limit: maxPromptTokens)
        }
        guard let maxKVSize, tokenCount > maxKVSize else { return }
        throw BackendError.promptExceedsKVCacheLimit(tokenCount: tokenCount, limit: maxKVSize)
    }

    private struct ModelEntry {
        let container: ModelContainer
        let weightsSizeBytes: Int64
    }

    private var modelCache: [String: ModelEntry] = [:]
    private var batchEngines: [String: BatchEngine] = [:]
    private var mtpDrafters: [String: MTPDrafterContainer] = [:]
    private var didRegisterMTPTypes = false
    private var didRegisterVLMMTPTypes = false
    private var loadingTasks: [String: Task<ModelEntry, Error>] = [:]
    private var cachedConfig: RuntimeConfig?
    private var lastUsedAt: [String: Date] = [:]
    private var idleEvictionTasks: [String: Task<Void, Never>] = [:]
    private var activeGenerations: [String: Int] = [:]
    private var cacheInvalidationCount = 0
    private var prefixCacheTracker = PrefixCacheTracker()
    #if DEBUG || ENABLE_TESTING
        private var lastAppliedDraftStrategy: DraftStrategy?
    #endif
    private let idleTimeoutSeconds: Int
    private let maxCachedModels: Int
    private let maxConcurrentInferenceSlots: Int
    private let compiledDecodeMultiSlotEnabled: Bool
    private let kvCachePolicy: KVCachePolicy
    private let prefixCachePolicy: PrefixCachePolicy
    private let sessionCache: SessionCache
    private let carriedSessionLane: CarriedSessionLane
    private let sessionKeyPolicy: SessionKeyResolver.Policy
    private let runtimeOverrides: RuntimeConfig.Overrides

    public init(
        idleTimeoutSeconds: Int = 0,
        maxCachedModels: Int = 1,
        maxConcurrentInferenceSlots: Int = 1,
        compiledDecodeMultiSlotEnabled: Bool = false,
        kvCachePolicy: KVCachePolicy = .auto,
        prefixCachePolicy: PrefixCachePolicy = .init(),
        runtimeOverrides: RuntimeConfig.Overrides = .init(),
        streamMode: MLXStreamMode = .scopedNewStream,
        maxPromptTokens: Int? = nil,
        residencyBudget: ModelResidencyBudget? = nil,
        maxCarriedSessions: Int = 1,
        implicitSessionReuseFromUser: Bool = true,
        implicitSessionReuseFromPrefix: Bool = false
    ) {
        self.idleTimeoutSeconds = idleTimeoutSeconds
        self.maxCachedModels = maxCachedModels
        self.maxConcurrentInferenceSlots = max(1, maxConcurrentInferenceSlots)
        self.compiledDecodeMultiSlotEnabled = compiledDecodeMultiSlotEnabled
        self.kvCachePolicy = kvCachePolicy
        self.prefixCachePolicy = prefixCachePolicy
        sessionCache = SessionCache(
            maxEntries: prefixCachePolicy.maxPrefixCachesPerModel
        )
        carriedSessionLane = CarriedSessionLane(maxActive: maxCarriedSessions)
        sessionKeyPolicy = SessionKeyResolver.Policy(
            implicitFromUser: implicitSessionReuseFromUser,
            implicitFromPrefix: implicitSessionReuseFromPrefix
        )
        let effectiveStreamMode = runtimeOverrides.streamMode ?? streamMode
        self.runtimeOverrides = RuntimeConfig.Overrides(
            topP: runtimeOverrides.topP,
            kvBits: runtimeOverrides.kvBits,
            kvGroup: runtimeOverrides.kvGroup,
            quantStart: runtimeOverrides.quantStart,
            maxKV: runtimeOverrides.maxKV,
            prefillStep: runtimeOverrides.prefillStep,
            streamMode: effectiveStreamMode
        )
        self.streamMode = effectiveStreamMode
        self.maxPromptTokens = maxPromptTokens
        self.residencyBudget = residencyBudget
    }

    public func unloadModel(name: String) async {
        idleEvictionTasks[name]?.cancel()
        idleEvictionTasks.removeValue(forKey: name)
        lastUsedAt.removeValue(forKey: name)
        clearCacheCoordinator(for: name)
        await sessionCache.clearModel(name)
        modelCache.removeValue(forKey: name)
        loadingTasks[name]?.cancel()
        loadingTasks.removeValue(forKey: name)
        if let engine = batchEngines[name] {
            await engine.shutdown()
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        batchEngines.removeValue(forKey: name)
        mtpDrafters.removeValue(forKey: name)
        cachedConfig = nil
        purgeGPU()
    }

    public func unloadAllModels(except name: String? = nil) async -> [String] {
        var names = Set<String>()
        names.formUnion(idleEvictionTasks.keys)
        names.formUnion(modelCache.keys)
        names.formUnion(loadingTasks.keys)
        names.formUnion(batchEngines.keys)
        names.formUnion(mtpDrafters.keys)
        if let name {
            names.remove(name)
        }
        let unloaded = names.sorted()

        for modelName in idleEvictionTasks.keys where modelName != name {
            idleEvictionTasks[modelName]?.cancel()
            idleEvictionTasks.removeValue(forKey: modelName)
            lastUsedAt.removeValue(forKey: modelName)
        }
        for modelName in modelCache.keys where modelName != name {
            clearCacheCoordinator(for: modelName)
            modelCache.removeValue(forKey: modelName)
        }
        for (modelName, task) in loadingTasks where modelName != name {
            task.cancel()
            loadingTasks.removeValue(forKey: modelName)
        }
        var enginesToShutdown: [BatchEngine] = []
        for modelName in batchEngines.keys where modelName != name {
            if let engine = batchEngines[modelName] {
                enginesToShutdown.append(engine)
            }
            batchEngines.removeValue(forKey: modelName)
        }
        for modelName in Array(mtpDrafters.keys) where modelName != name {
            mtpDrafters.removeValue(forKey: modelName)
        }
        for engine in enginesToShutdown {
            await engine.shutdown()
        }
        if !enginesToShutdown.isEmpty {
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        for modelName in unloaded {
            await sessionCache.clearModel(modelName)
        }
        cachedConfig = nil
        purgeGPU()
        return unloaded
    }

    public func preloadModel(at path: String, name: String) async throws {
        try await MLXInferenceStream.withDefaultStream { @Sendable in
            _ = try await self.loadContainer(modelPath: path, name: name)
        }
    }

    private func getOrCreateBatchEngine(for modelName: String, container: ModelContainer) async -> BatchEngine {
        if let existing = batchEngines[modelName] {
            let isShutdown = await existing.isShutdown
            if !isShutdown {
                return existing
            }
        }
        let engine = await container.makeBatchEngine(maxBatchSize: maxConcurrentInferenceSlots)
        batchEngines[modelName] = engine
        return engine
    }

    private func shouldEnableCompiledBatchDecode() -> Bool {
        // Phase 17: multi-slot compiled decode stays opt-in until it proves
        // Metal-stable under live two-slot traffic (MetalStreamOwnershipTests).
        maxConcurrentInferenceSlots == 1 || compiledDecodeMultiSlotEnabled
    }

    /// MTP, block-diffusion strategies, and thinking budgets bypass the
    /// BatchEngine path via `generateDirect`. Block diffusion must use the
    /// strategy-aware `MLXLMCommon.generate` overload: a plain TokenIterator
    /// would otherwise discard its draft strategy.
    /// DFlash 2 refuses reasoning budgets and thinking (the reference falls
    /// back to ordinary decoding): nil routes the request down the plain
    /// path, which handles both losslessly.
    private static func dflash2StrategyOrPlain(
        _ strategy: DraftStrategy,
        drafterPath: String,
        blockSize: Int,
        parameters: GenerationParameters
    ) -> MLXLMCommon.DraftStrategy? {
        guard parameters.enableThinking != true, parameters.thinkingBudgetTokens == nil else { return nil }
        return .dflash2(drafterPath: URL(fileURLWithPath: drafterPath), blockSize: blockSize)
    }

    /// Maps the request-level draft strategy onto the engine-level strategy.
    /// Returns the mapped strategy plus the MTP block size when present.
    /// DFlash 2 refuses thinking/budgets (nil = plain path); DFlash/DDTree
    /// require a drafter path to be useful.
    private static func mappedDraftStrategy(
        parameters: GenerationParameters,
        genParams: GenerateParameters
    ) -> (MLXLMCommon.DraftStrategy?, Int?) {
        var mtpBlockSize: Int?
        var mapped: MLXLMCommon.DraftStrategy?
        if let strategy = parameters.draftStrategy {
            switch strategy {
            case let .dflash(blockSize):
                if let drafterPath = parameters.draftModelPath {
                    mapped = .dflash(
                        drafterPath: URL(fileURLWithPath: drafterPath), blockSize: blockSize
                    )
                }
            case let .ddtree(branchingBudget, blockSize):
                if let drafterPath = parameters.draftModelPath {
                    mapped = .ddtree(
                        drafterPath: URL(fileURLWithPath: drafterPath),
                        branchingBudget: branchingBudget, blockSize: blockSize
                    )
                }
            case let .dflash2(drafterPath, blockSize):
                mapped = Self.dflash2StrategyOrPlain(
                    strategy, drafterPath: drafterPath, blockSize: blockSize,
                    parameters: parameters
                )
            case let .mtp(blockSize):
                mtpBlockSize = blockSize
            case .autoregressive:
                break
            }
        }
        return (mapped, mtpBlockSize)
    }

    static func routesToDirectGeneration(
        draftStrategy: DraftStrategy?,
        thinkingBudgetTokens: Int?
    ) -> Bool {
        if thinkingBudgetTokens != nil {
            return true
        }
        switch draftStrategy {
        case .mtp, .dflash, .ddtree, .dflash2: return true
        default: return false
        }
    }

    private func generateWithBatchEngine(
        modelPath: String,
        modelName: String,
        container: ModelContainer,
        messages: [MLXLMCommon.Chat.Message],
        requestMessages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolsSpec: [[String: any Sendable]]?,
        thinkingContext: [String: any Sendable]?
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let runtime = await getConfig()
        let batchStopSeqs = effectiveStopSequences(stopSequences, tools: tools)
        var genParams = runtime.makeParameters(
            temperature: parameters.temperature ?? 0.7,
            maxTokens: parameters.maxTokens,
            topP: parameters.topPOverride,
            topK: parameters.topKOverride,
            minP: parameters.minPOverride,
            repetitionPenalty: parameters.repetitionPenalty,
            presencePenalty: parameters.presencePenalty,
            frequencyPenalty: parameters.frequencyPenalty,
            enableCompiledBatchDecode: shouldEnableCompiledBatchDecode()
        )
        genParams.extraStopStrings = batchStopSeqs
        genParams.toolCallPolicy = Self.generationToolCallPolicy
        #if DEBUG || ENABLE_TESTING
            lastAppliedDraftStrategy = nil
        #endif

        let configName = await container.configuration.name
        if
            modelName.lowercased().contains("gemma-4")
            || configName.lowercased().contains("gemma-4")
        {
            genParams.enableCompiledBatchDecode = false
        }

        let (mappedStrategy, mtpBlockSize) = Self.mappedDraftStrategy(
            parameters: parameters, genParams: genParams
        )
        genParams.draftStrategy = mappedStrategy
        #if DEBUG || ENABLE_TESTING
            lastAppliedDraftStrategy = parameters.draftStrategy
        #endif

        // Thinking budgets and client-requested draft strategies always take
        // the direct path. A profile-resolved strategy (e.g. `auto` discovering
        // an on-disk drafter) does NOT: carried sessions prefer KV reuse over
        // speculation the client never asked for, and stateless traffic still
        // reaches the direct path through the fall-through below.
        let explicitDraftRoutes =
            parameters.draftStrategy != nil && !parameters.draftStrategyFromProfile
        if
            parameters.thinkingBudgetTokens != nil
            || explicitDraftRoutes
        {
            return try await generateDirect(
                modelPath: modelPath,
                modelName: modelName,
                container: container,
                messages: messages,
                genParams: genParams,
                toolsSpec: toolsSpec,
                thinkingContext: thinkingContext,
                mtpBlockSize: mtpBlockSize,
                thinkingBudgetTokens: parameters.thinkingBudgetTokens,
                draftModelPath: parameters.draftModelPath
            )
        }

        // Tool-bearing and plain-text requests with a session key carry the
        // previous turn's KV cache through ChatSession. Draft strategies,
        // thinking budgets, and media keep their existing paths. The carried
        // lane bounds simultaneous sessions so BatchEngine concurrency is
        // preserved (c3 matrix 2026-10-23).
        let hasMedia = messages.contains {
            !$0.images.isEmpty || !$0.videos.isEmpty || !$0.audios.isEmpty
        }
        if !hasMedia {
            let resolvedSessionKey = SessionKeyResolver.resolve(
                explicit: parameters.clientSessionId,
                user: parameters.user,
                cacheHint: parameters.cacheHint,
                policy: sessionKeyPolicy
            )
            if let resolvedSessionKey {
                let cacheKey = SessionCache.key(modelName: modelName, sessionId: resolvedSessionKey)
                let laneAvailable = await carriedSessionLane.acquire(key: cacheKey)
                // Profile-resolved speculation (draftStrategy/mtpBlockSize set
                // by `auto`) does not exclude reuse — only client-requested
                // speculation does, and those requests were routed above.
                let decision = SessionReusePolicy.decide(
                    sessionKey: resolvedSessionKey,
                    hasTools: !tools.isEmpty,
                    hasMedia: false,
                    draftStrategy: nil,
                    mtpBlockSize: nil,
                    thinkingBudgetTokens: nil,
                    slots: maxConcurrentInferenceSlots,
                    laneAvailable: laneAvailable
                )
                if case .reuse = decision {
                    // A carried turn runs plain decode: drop profile-resolved
                    // speculation so ChatSession is not pulled into a draft
                    // strategy the client never requested.
                    var carriedGenParams = genParams
                    carriedGenParams.draftStrategy = nil
                    let sessionMessages = requestMessages
                    if let sessionStream = await sessionCache.stream(
                        key: cacheKey,
                        container: container,
                        incoming: sessionMessages,
                        parameters: carriedGenParams,
                        additionalContext: thinkingContext,
                        tools: toolsSpec
                    ) {
                        return streamSessionEvents(sessionStream, key: cacheKey)
                    }
                }
                if laneAvailable {
                    await carriedSessionLane.release(key: cacheKey)
                }
            }
        }

        // Stateless fall-through: the direct path owns tool-bearing requests
        // (full handler stack — reasoning segmentation + framed tool-call
        // parsing; the BatchEngine detokenizer would leak both into raw
        // content, live capture 2026-11-06) and any resolved draft strategy
        // (profile-resolved MTP or DFlash still runs here); everything else
        // stays on BatchEngine.
        if !tools.isEmpty || parameters.draftStrategy != nil {
            return try await generateDirect(
                modelPath: modelPath,
                modelName: modelName,
                container: container,
                messages: messages,
                genParams: genParams,
                toolsSpec: toolsSpec,
                thinkingContext: thinkingContext,
                mtpBlockSize: mtpBlockSize,
                thinkingBudgetTokens: parameters.thinkingBudgetTokens,
                draftModelPath: parameters.draftModelPath
            )
        }

        nonisolated(unsafe) let fullInput = MLXLMCommon.UserInput(
            chat: messages,
            processing: .init(),
            tools: toolsSpec,
            additionalContext: thinkingContext
        )
        let input = try await container.prepare(input: fullInput)
        try Self.validatePromptTokenCount(
            input.text.tokens.size, maxKVSize: genParams.maxKVSize, maxPromptTokens: maxPromptTokens
        )
        let engine = await getOrCreateBatchEngine(for: modelName, container: container)
        let stream = await engine.generate(input: input, parameters: genParams)
        return Self.attributingPromptTokens(
            streamRuntimeEvents(from: stream),
            promptTokens: input.text.tokens.size
        )
    }

    private func generateDirect(
        modelPath: String,
        modelName: String,
        container: ModelContainer,
        messages: [MLXLMCommon.Chat.Message],
        genParams: GenerateParameters,
        toolsSpec: [[String: any Sendable]]?,
        thinkingContext: [String: any Sendable]?,
        mtpBlockSize: Int?,
        thinkingBudgetTokens: Int?,
        draftModelPath: String?
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        nonisolated(unsafe) let capturedMessages = messages
        let capturedToolsSpec = toolsSpec
        let capturedThinkingContext = thinkingContext
        let capturedGenParams = genParams
        let capturedBudget = thinkingBudgetTokens
        let drafterModel: (any MTPDrafterModel)?
        if mtpBlockSize != nil {
            let drafterPath = draftModelPath ?? modelPath
            let drafterContainer = try await loadMTPDrafter(
                modelPath: drafterPath,
                name: modelName,
                targetPath: modelPath
            )
            drafterModel = await drafterContainer.perform { UncheckedMTPDrafter(model: $0.model) }.model
        } else {
            drafterModel = nil
        }
        nonisolated(unsafe) let capturedDrafter = drafterModel
        let capturedMTPBlockSize = mtpBlockSize

        nonisolated(unsafe) var directPromptTokens = 0
        let genStream: AsyncStream<Generation> = try await container.perform { context in
            let fullInput = MLXLMCommon.UserInput(
                chat: capturedMessages,
                processing: .init(),
                tools: capturedToolsSpec,
                additionalContext: capturedThinkingContext
            )
            let lmInput = try await context.processor.prepare(input: fullInput)
            directPromptTokens = lmInput.text.tokens.size
            try Self.validatePromptTokenCount(
                lmInput.text.tokens.size,
                maxKVSize: capturedGenParams.maxKVSize,
                maxPromptTokens: maxPromptTokens
            )
            var components = GenerationComponents()
            if let budget = capturedBudget {
                guard let reasoning = context.configuration.reasoningConfig else {
                    throw ThinkingBudgetError.unsupportedReasoningProtocol
                }
                components = try components.applyingThinkingBudget(
                    ThinkingBudgetConfiguration(maximumTokenCount: budget),
                    reasoning: reasoning,
                    tokenizer: context.tokenizer
                )
            }
            if let drafter = capturedDrafter, let blockSize = capturedMTPBlockSize {
                return try MLXLMCommon.generate(
                    input: lmInput,
                    parameters: capturedGenParams,
                    context: context,
                    mtpDrafter: drafter,
                    blockSize: blockSize,
                    components: components
                )
            }
            if capturedGenParams.draftStrategy?.usesBlockDiffusion == true {
                // Route through the dispatching generate overload — the one
                // that constructs SpecDecStrategyTokenIterator for block
                // diffusion. The default (input:parameters:context:components:
                // tools:) overload builds a plain TokenIterator and would
                // silently ignore the draft strategy.
                // DFlash 2 runs under the fresh-cache reprefill contract:
                // usesFullReprefill requires no typed KV configuration AND no
                // legacy overrides (maxKVSize is auto-derived from wired
                // headroom and would otherwise silently downgrade the turn to
                // plain decode). Context-length capping is forfeited for the
                // turn; maxTokens still bounds it.
                var specParams = capturedGenParams
                specParams.kvCache = nil
                specParams.maxKVSize = nil
                return try MLXLMCommon.generate(
                    input: lmInput,
                    cache: nil,
                    state: nil,
                    parameters: specParams,
                    context: context,
                    components: components,
                    tools: capturedToolsSpec
                )
            }
            return try MLXLMCommon.generate(
                input: lmInput,
                parameters: capturedGenParams,
                context: context,
                components: components,
                tools: capturedToolsSpec
            )
        }

        return Self.attributingPromptTokens(
            streamRuntimeEvents(from: genStream),
            promptTokens: directPromptTokens
        )
    }

    /// Wraps a generation event stream so that a stream ending without natural
    /// usage still attributes the prompt tokens. Usage normally arrives only
    /// at natural completion; when a client disconnects mid-generation
    /// (cancel-on-disconnect) or the stream errors out mid-generation
    /// (e.g. residency eviction), the request log would otherwise record
    /// completion tokens with no prompt count. The wrapper counts emitted
    /// `.tokens` events and, if no `.usage` arrived, appends a synthetic one
    /// with the prompt count known since prepare — including on the error
    /// path, before rethrowing. Natural usage streams are forwarded
    /// untouched.
    static func attributingPromptTokens(
        _ source: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        promptTokens: Int
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var completionTokens = 0
                var sawNaturalUsage = false
                do {
                    for try await event in source {
                        if case .tokens = event {
                            completionTokens += 1
                        }
                        if case .usage = event {
                            sawNaturalUsage = true
                        }
                        continuation.yield(event)
                    }
                } catch is CancellationError {
                    // Fall through: cancellation must not lose attribution.
                } catch {
                    if !sawNaturalUsage {
                        continuation.yield(.usage(
                            promptTokens: promptTokens,
                            completionTokens: completionTokens,
                            cachedTokens: 0,
                            loopDetected: false
                        ))
                    }
                    continuation.finish(throwing: error)
                    return
                }
                if !sawNaturalUsage {
                    continuation.yield(.usage(
                        promptTokens: promptTokens,
                        completionTokens: completionTokens,
                        cachedTokens: 0,
                        loopDetected: false
                    ))
                }
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    /// Maps `Generation` events to `ModelRuntimeEvent`s. The returned stream
    /// owns both the forwarding task and the upstream generation task: when
    /// the consumer stops or is cancelled, both are cancelled so no
    /// generation outlives its consumer.
    static func usageCounts(
        from info: GenerateCompletionInfo
    ) -> (promptTokens: Int, completionTokens: Int, cachedTokens: Int) {
        (
            info.totalPromptTokenCount,
            info.generationTokenCount,
            info.cachedPromptTokenCount
        )
    }

    private static func runtimeEvents(from event: Generation) -> [ModelRuntimeEvent] {
        switch event {
        case let .chunk(text):
            return [.tokens(text)]
        case let .reasoning(text):
            return [.reasoning(text)]
        case let .toolCall(tc):
            let argsData = try? JSONSerialization
                .data(withJSONObject: tc.function.arguments.mapValues { $0.anyValue })
            let argsJSON = argsData.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            return [.toolInvocation(name: tc.function.name, argsJSON: argsJSON)]
        case let .rejectedToolCall(rejection):
            return [.rejectedToolCall(
                reason: rejection.reason.rawValue,
                toolName: rejection.toolName
            )]
        case .steering:
            // ChatSession mid-turn steering lifecycle events (#608). The
            // server exposes no steering API, so these never fire; mapped to
            // no runtime events rather than leaking internal bookkeeping.
            return []
        case let .info(info):
            let usage = Self.usageCounts(from: info)
            return [
                .usage(
                    promptTokens: usage.promptTokens,
                    completionTokens: usage.completionTokens,
                    cachedTokens: usage.cachedTokens,
                    loopDetected: false
                ),
                .generationStats(GenerationRuntimeStats(info: info))
            ]
        }
    }

    private func streamRuntimeEvents(
        from genStream: AsyncStream<Generation>,
        generationTask: Task<Void, Never>? = nil
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (output, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let forwardTask = Task {
            for await event in genStream {
                for mapped in Self.runtimeEvents(from: event) {
                    if case .terminated = continuation.yield(mapped) {
                        break
                    }
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in
            forwardTask.cancel()
            generationTask?.cancel()
        }
        return output
    }

    private func streamSessionEvents(
        _ stream: AsyncThrowingStream<Generation, Error>,
        key: String
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (output, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let forwardTask = Task {
            var assistantText = ""
            var toolCalls: [SessionMessageSignature.ToolCallIdentity] = []
            do {
                for try await event in stream {
                    if case let .chunk(text) = event {
                        assistantText += text
                    }
                    if case let .toolCall(call) = event {
                        let argsData = try? JSONSerialization.data(
                            withJSONObject: call.function.arguments.mapValues { $0.anyValue }
                        )
                        toolCalls.append(
                            SessionMessageSignature.ToolCallIdentity(
                                name: call.function.name,
                                argumentsJSON: argsData.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                            )
                        )
                    }
                    for mapped in Self.runtimeEvents(from: event) {
                        if case .terminated = continuation.yield(mapped) {
                            break
                        }
                    }
                }
                await sessionCache.finish(key: key, assistantText: assistantText, toolCalls: toolCalls)
                let carriedOutcome = await sessionCache.lastRecordedOutcome()
                prefixCacheTracker.recordCarriedOutcome(reused: carriedOutcome == "reuse")
                await carriedSessionLane.release(key: key)
                continuation.finish()
            } catch {
                await sessionCache.fail(key: key)
                await carriedSessionLane.release(key: key)
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { @Sendable _ in forwardTask.cancel() }
        return output
    }

    private func loadMTPDrafter(
        modelPath: String,
        name: String,
        targetPath: String
    ) async throws -> MTPDrafterContainer {
        if let existing = mtpDrafters[name] {
            return existing
        }
        let drafterURL = URL(fileURLWithPath: modelPath)
        let targetIsVision = isVisionModel(at: URL(fileURLWithPath: targetPath))
        let container: MTPDrafterContainer
        if targetIsVision {
            if !didRegisterVLMMTPTypes {
                await Qwen35VLMMTPRegistration.register()
                didRegisterVLMMTPTypes = true
            }
            container = try await MTPDrafterModelFactory.visionLanguage.loadContainer(
                from: drafterURL,
                using: #huggingFaceTokenizerLoader()
            )
        } else {
            if !didRegisterMTPTypes {
                await Qwen35TextMTPRegistration.register()
                didRegisterMTPTypes = true
            }
            container = try await MTPDrafterModelFactory.shared.loadContainer(
                from: drafterURL,
                using: #huggingFaceTokenizerLoader()
            )
        }
        mtpDrafters[name] = container
        return container
    }

    public nonisolated func generate(
        requestId _: String,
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
            await self.markGenerationStarted(for: modelName)
            do {
                try await MLXInferenceStream.withDefaultStream { @Sendable in
                    let source = try await self.runGeneration(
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
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
            await self.markGenerationFinished(for: modelName)
        }
        continuation.onTermination = { @Sendable _ in task.cancel() }
        return stream
    }

    private func runGeneration(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        if Task.isCancelled {
            throw CancellationError()
        }

        let entry = try await loadContainer(modelPath: modelPath, name: modelName)
        let mlxMessages = mapOpenAIChatToMLX(messages)
        let toolsSpec = makeTokenizerTools(tools: tools, toolChoice: toolChoice)
        let stopSeqs = await effectiveStopSequences(
            stopSequences,
            tools: tools,
            toolCallFormat: entry.container.configuration.toolCallFormat
        )
        let thinkingContext: [String: any Sendable]? = parameters.enableThinking.map { ["enable_thinking": $0] }
        let resolvedParameters = await resolveGenerationParameters(
            parameters,
            messages: messages,
            tools: tools,
            container: entry.container,
            modelPath: modelPath
        )
        prefixCacheTracker.recordLookup(
            modelName: modelName,
            sessionId: resolvedParameters.sessionId,
            cacheHint: resolvedParameters.cacheHint
        )

        let generationStream = try await generateWithBatchEngine(
            modelPath: modelPath,
            modelName: modelName,
            container: entry.container,
            messages: mlxMessages,
            requestMessages: messages,
            parameters: resolvedParameters,
            stopSequences: stopSeqs,
            tools: tools,
            toolsSpec: toolsSpec,
            thinkingContext: thinkingContext
        )
        return attachCacheCommit(
            to: generationStream,
            modelName: modelName,
            sessionId: resolvedParameters.sessionId,
            cacheHint: resolvedParameters.cacheHint
        )
    }

    private func attachCacheCommit(
        to stream: AsyncThrowingStream<ModelRuntimeEvent, Error>,
        modelName: String,
        sessionId: String?,
        cacheHint: String?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (output, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let policy = prefixCachePolicy
        let task = Task {
            do {
                for try await event in stream {
                    if case .terminated = continuation.yield(event) {
                        break
                    }
                }
                if !Task.isCancelled {
                    self.commitPrefixCache(
                        modelName: modelName,
                        sessionId: sessionId,
                        cacheHint: cacheHint,
                        maxPrefixCachesPerModel: policy.maxPrefixCachesPerModel
                    )
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { @Sendable _ in
            task.cancel()
        }
        return output
    }

    private func commitPrefixCache(
        modelName: String,
        sessionId: String?,
        cacheHint: String?,
        maxPrefixCachesPerModel: Int
    ) {
        prefixCacheTracker.commit(
            modelName: modelName,
            sessionId: sessionId,
            cacheHint: cacheHint,
            maxPrefixCachesPerModel: maxPrefixCachesPerModel
        )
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

        try await enforceResidencyBudget(candidatePath: modelPath)

        let policy = prefixCachePolicy
        let task = Task<ModelEntry, Error> {
            try await MLXInferenceStream.withDefaultStream { @Sendable in
                let url = URL(fileURLWithPath: modelPath)
                return try await Self.loadModelEntry(from: url, modelName: name, policy: policy)
            }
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
            purgeGPU()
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
            var enginesToShutdown: [BatchEngine] = []
            for modelName in lruNames {
                clearCacheCoordinator(for: modelName)
                await sessionCache.clearModel(modelName)
                modelCache.removeValue(forKey: modelName)
                if let engine = batchEngines[modelName] {
                    enginesToShutdown.append(engine)
                }
                batchEngines.removeValue(forKey: modelName)
                mtpDrafters.removeValue(forKey: modelName)
                idleEvictionTasks[modelName]?.cancel()
                idleEvictionTasks.removeValue(forKey: modelName)
                lastUsedAt.removeValue(forKey: modelName)
            }
            for engine in enginesToShutdown {
                await engine.shutdown()
            }
            if !enginesToShutdown.isEmpty {
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            cachedConfig = nil
            purgeGPU()
        }
    }

    /// Refuses a load that would push total resident weights past the budget,
    /// evicting LRU models first. Runs before any weight I/O for the candidate.
    private func enforceResidencyBudget(candidatePath: String) async throws {
        guard let budget = residencyBudget else { return }
        let candidateBytes = computeWeightsSizeBytes(at: URL(fileURLWithPath: candidatePath))
        switch budget.admit(candidateBytes: candidateBytes, residentBytes: totalWeightsBytes()) {
        case .fits:
            return
        case let .fitsAfterEvicting(needed):
            var remaining = needed
            let victims = modelCache
                .sorted { (lastUsedAt[$0.key] ?? .distantPast) < (lastUsedAt[$1.key] ?? .distantPast) }
                .map(\.key)
            for victim in victims where remaining > 0 {
                remaining -= modelCache[victim]?.weightsSizeBytes ?? 0
                await evictCachedModel(victim)
            }
            if candidateBytes + totalWeightsBytes() > budget.limitBytes {
                throw SchedulerError.exceedsResidencyBudget(
                    modelBytes: candidateBytes, budgetBytes: budget.limitBytes
                )
            }
        case .exceeds:
            throw SchedulerError.exceedsResidencyBudget(
                modelBytes: candidateBytes, budgetBytes: budget.limitBytes
            )
        }
    }

    private func evictCachedModel(_ modelName: String) async {
        clearCacheCoordinator(for: modelName)
        await sessionCache.clearModel(modelName)
        modelCache.removeValue(forKey: modelName)
        if let engine = batchEngines[modelName] {
            await engine.shutdown()
        }
        batchEngines.removeValue(forKey: modelName)
        mtpDrafters.removeValue(forKey: modelName)
        idleEvictionTasks[modelName]?.cancel()
        idleEvictionTasks.removeValue(forKey: modelName)
        lastUsedAt.removeValue(forKey: modelName)
        cachedConfig = nil
        purgeGPU()
    }

    private func purgeGPU() {
        MLXInferenceStream.withDefaultStream {
            MLXInferenceStream.withLock {
                MLXInferenceStream.gpu.synchronize()
                Memory.clearCache()
                MLXInferenceStream.gpu.synchronize()
            }
        }
    }

    private func markGenerationStarted(for name: String) {
        activeGenerations[name, default: 0] += 1
        idleEvictionTasks[name]?.cancel()
        idleEvictionTasks.removeValue(forKey: name)
    }

    private func markGenerationFinished(for name: String) {
        let remaining = max(0, (activeGenerations[name] ?? 0) - 1)
        if remaining == 0 {
            activeGenerations.removeValue(forKey: name)
            lastUsedAt[name] = Date()
            scheduleIdleEviction(for: name)
        } else {
            activeGenerations[name] = remaining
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
        guard activeGenerations[name] == nil, let lastUsed = lastUsedAt[name] else { return }
        let elapsed = Date().timeIntervalSince(lastUsed)
        guard elapsed >= Double(timeoutSeconds) else { return }
        clearCacheCoordinator(for: name)
        modelCache.removeValue(forKey: name)
        if let engine = batchEngines[name] {
            await engine.shutdown()
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        batchEngines.removeValue(forKey: name)
        mtpDrafters.removeValue(forKey: name)
        lastUsedAt.removeValue(forKey: name)
        idleEvictionTasks.removeValue(forKey: name)
        cachedConfig = nil
        purgeGPU()
    }

    private func totalWeightsBytes() -> Int64 {
        modelCache.values.reduce(Int64(0)) { $0 + $1.weightsSizeBytes }
    }

    private func clearCacheCoordinator(for name: String) {
        prefixCacheTracker.clear(modelName: name)
        guard let coordinator = modelCache[name]?.container.cacheCoordinator else {
            return
        }
        coordinator.clear()
        cacheInvalidationCount += 1
    }

    private func getConfig() async -> RuntimeConfig {
        if let cachedConfig {
            return cachedConfig
        }
        let config = await RuntimeConfig.snapshot(
            modelWeightsBytes: totalWeightsBytes(),
            policy: kvCachePolicy,
            overrides: runtimeOverrides
        )
        cachedConfig = config
        return config
    }

    public func prefixCacheStats() async -> PrefixCacheStats {
        var stats = prefixCacheTracker.makeStats(invalidations: cacheInvalidationCount)
        stats.hits = stats.sessionCacheHits + stats.prefixCacheHits
        stats.misses = stats.sessionCacheMisses + stats.prefixCacheMisses
        return stats
    }

    public func concurrencySnapshot() async -> BackendConcurrencySnapshot? {
        var pendingCount = 0
        var activeCount = 0
        for engine in batchEngines.values {
            pendingCount += await engine.pendingCount
            activeCount += await engine.activeCount
        }
        return BackendConcurrencySnapshot(pendingCount: pendingCount, activeCount: activeCount)
    }

    private static func loadModelEntry(
        from modelURL: URL,
        modelName: String,
        policy: PrefixCachePolicy
    ) async throws -> ModelEntry {
        let isVLM = isVisionModel(at: modelURL)
        let container = try await loadContainerForURL(modelURL, isVLM: isVLM)
        if container.cacheCoordinator == nil {
            try container.enableCaching(config: policy.makeCacheCoordinatorConfig(modelKey: modelName))
        }
        let weightsSizeBytes = computeWeightsSizeBytes(at: modelURL)
        return ModelEntry(
            container: container,
            weightsSizeBytes: weightsSizeBytes
        )
    }

    private func resolveGenerationParameters(
        _ parameters: GenerationParameters,
        messages: [OpenAIModels.ChatMessage],
        tools: [OpenAIModels.ToolDefinition],
        container: ModelContainer,
        modelPath: String
    ) async -> GenerationParameters {
        guard parameters.cacheHint == nil else { return parameters }

        let systemContent = messages.first(where: { $0.role == "system" })?.textContent ?? ""
        let toolNames = tools.map(\.function.name)
        // The hint hashes TOKEN ids, which are text tokens regardless of
        // vision capability — excluding vision models here collapsed every
        // no-system conversation onto one coarse key (found via the Phase 32
        // long-context reproduction: turn 2 missed with an identical head).
        let prefixTokens: [Int]
        if
            prefixCachePolicy.maxPrefixKeyTokens > 0,
            container.cacheCoordinator != nil
        {
            let mlxMessages = mapOpenAIChatToMLX(messages)
            prefixTokens = await (try? Self.tokenizeMessages(
                container: container,
                messages: mlxMessages,
                toolsSpec: makeTokenizerTools(tools: tools, toolChoice: nil)
            )) ?? []
        } else {
            prefixTokens = []
        }

        let cacheHint = PrefixCacheKeyBuilder.cacheKey(
            systemContent: systemContent,
            toolNames: toolNames,
            prefixTokens: prefixTokens,
            policy: prefixCachePolicy
        )

        return GenerationParameters(
            temperature: parameters.temperature,
            maxTokens: parameters.maxTokens,
            topPOverride: parameters.topPOverride,
            topKOverride: parameters.topKOverride,
            minPOverride: parameters.minPOverride,
            repetitionPenalty: parameters.repetitionPenalty,
            presencePenalty: parameters.presencePenalty,
            frequencyPenalty: parameters.frequencyPenalty,
            sessionId: parameters.sessionId,
            cacheHint: cacheHint,
            clientSessionId: parameters.clientSessionId,
            user: parameters.user,
            priority: parameters.priority,
            draftModelId: parameters.draftModelId,
            draftModelPath: parameters.draftModelPath,
            numDraftTokens: parameters.numDraftTokens,
            topLogprobs: parameters.topLogprobs,
            enableThinking: parameters.enableThinking,
            thinkingBudgetTokens: parameters.thinkingBudgetTokens,
            draftStrategy: parameters.draftStrategy,
            draftStrategyFromProfile: parameters.draftStrategyFromProfile
        )
    }

    private static func tokenizeMessages(
        container: ModelContainer,
        messages: [MLXLMCommon.Chat.Message],
        toolsSpec: [[String: any Sendable]]?
    ) async throws -> [Int] {
        nonisolated(unsafe) let capturedMessages = messages
        let capturedToolsSpec = toolsSpec
        return try await container.perform { context in
            let fullInput = MLXLMCommon.UserInput(
                chat: capturedMessages,
                processing: .init(),
                tools: capturedToolsSpec
            )
            let lmInput = try await context.processor.prepare(input: fullInput)
            return lmInput.text.tokens.asArray(Int.self)
        }
    }

    private struct UncheckedMTPDrafter: @unchecked Sendable {
        let model: any MTPDrafterModel
    }

    static func loadContainerForURL(_ url: URL, isVLM: Bool) async throws -> ModelContainer {
        await FlintModelRegistration.register()
        if isVLM {
            return try await VLMModelFactory.shared.loadContainer(
                from: url, using: #huggingFaceTokenizerLoader()
            )
        }
        return try await loadModelContainer(
            from: url, using: #huggingFaceTokenizerLoader()
        )
    }
}

#if DEBUG || ENABLE_TESTING
    extension MLXGenerationBackend {
        func _testCachedModelNames() -> Set<String> {
            Set(modelCache.keys)
        }

        func _testActiveModelCount() -> Int {
            modelCache.count
        }

        func _testHasIdleEvictionTask(for name: String) -> Bool {
            idleEvictionTasks[name] != nil
        }

        func _testIdleTimeoutSeconds() -> Int {
            idleTimeoutSeconds
        }

        func _testMaxConcurrentInferenceSlots() -> Int {
            maxConcurrentInferenceSlots
        }

        func _testShouldEnableCompiledBatchDecode() -> Bool {
            shouldEnableCompiledBatchDecode()
        }

        func _testCacheCoordinator(for name: String) -> CacheCoordinator? {
            modelCache[name]?.container.cacheCoordinator
        }

        func _testPrefixCachePolicy() -> PrefixCachePolicy {
            prefixCachePolicy
        }

        func _testCacheInvalidationCount() -> Int {
            cacheInvalidationCount
        }

        func _testLastAppliedDraftStrategy() -> DraftStrategy? {
            lastAppliedDraftStrategy
        }

        func _testLastSessionReuse() async -> Bool {
            await sessionCache.debugLastReuse()
        }

        func _testLastSessionHistoryCount() async -> Int {
            await sessionCache.debugLastHistoryCount()
        }

        func _testLastSessionOutcome() async -> String {
            await sessionCache.debugLastOutcome()
        }

        func _testSessionHistory(modelName: String, sessionId: String) async
            -> [SessionMessageSignature]
        {
            await sessionCache.debugHistory(
                key: SessionCache.key(modelName: modelName, sessionId: sessionId)
            )
        }

        func _testSimulateCompletedGeneration(
            modelName: String,
            sessionId: String?,
            cacheHint: String?
        ) {
            prefixCacheTracker.recordLookup(
                modelName: modelName,
                sessionId: sessionId,
                cacheHint: cacheHint
            )
            prefixCacheTracker.commit(
                modelName: modelName,
                sessionId: sessionId,
                cacheHint: cacheHint,
                maxPrefixCachesPerModel: prefixCachePolicy.maxPrefixCachesPerModel
            )
        }

        func _testRecordCacheLookup(
            modelName: String,
            sessionId: String?,
            cacheHint: String?
        ) {
            prefixCacheTracker.recordLookup(
                modelName: modelName,
                sessionId: sessionId,
                cacheHint: cacheHint
            )
        }

        func _testRecordCarriedOutcome(reused: Bool) {
            prefixCacheTracker.recordCarriedOutcome(reused: reused)
        }
    }
#endif
