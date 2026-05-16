import CoreImage
import Foundation
import MLX
import MLXLLM
@preconcurrency import MLXLMCommon
import OSLog

func deepCopyCache(_ source: [any KVCache]) -> [any KVCache] {
    source.map { $0.copy() }
}

public func effectiveCacheOffset(_ cache: [any KVCache]) -> Int {
    for layer in cache {
        if layer is ArraysCache {
            continue
        }
        return layer.offset
    }

    return cache.first?.offset ?? 0
}

public enum MLXGenerationEngine {
    private static let maxImageSize = CGSize(width: 1024, height: 1024)
    private final class ResultBox: @unchecked Sendable {
        let stream: AsyncStream<MLXLMCommon.TokenGeneration>
        let tokenizer: any Tokenizer
        let cache: CacheBox
        let promptTokens: [Int]
        let generationTask: Task<Void, Never>
        let toolCallFormat: ToolCallFormat
        let snapshotCache: CacheBox?
        let snapshotTokens: [Int]?
        let cachedTokenCount: Int

        init(
            stream: AsyncStream<MLXLMCommon.TokenGeneration>,
            tokenizer: any Tokenizer,
            cache: CacheBox,
            promptTokens: [Int],
            generationTask: Task<Void, Never>,
            toolCallFormat: ToolCallFormat,
            snapshotCache: CacheBox?,
            snapshotTokens: [Int]?,
            cachedTokenCount: Int = 0
        ) {
            self.stream = stream
            self.tokenizer = tokenizer
            self.cache = cache
            self.promptTokens = promptTokens
            self.generationTask = generationTask
            self.toolCallFormat = toolCallFormat
            self.snapshotCache = snapshotCache
            self.snapshotTokens = snapshotTokens
            self.cachedTokenCount = cachedTokenCount
        }
    }

    private static func downscaleIfNeeded(_ image: CIImage) -> CIImage {
        let widthScale = maxImageSize.width / image.extent.width
        let heightScale = maxImageSize.height / image.extent.height
        let scale = min(widthScale, heightScale, 1.0)
        guard scale < 1.0 else {
            return image
        }
        return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }

    private static func preprocessImages(in chat: [MLXLMCommon.Chat.Message]) -> [MLXLMCommon.Chat.Message] {
        chat.map { message in
            let processedImages = message.images.map { inputImage in
                switch inputImage {
                case let .ciImage(image):
                    MLXLMCommon.UserInput.Image.ciImage(downscaleIfNeeded(image))
                default:
                    inputImage
                }
            }

            return MLXLMCommon.Chat.Message(
                role: message.role,
                content: message.content,
                images: processedImages,
                videos: message.videos
            )
        }
    }

    private static func shouldUseTwoPhasePrefill(
        canAttemptTwoPhase: Bool,
        modelCacheIsNonTrimmable: Bool,
        promptTokenCount: Int,
        stableTokenCount: Int,
        hasExistingCache: Bool
    ) -> Bool {
        let clampedStableTokenCount = min(stableTokenCount, promptTokenCount)
        let generationPrefixLength = promptTokenCount - clampedStableTokenCount
        return canAttemptTwoPhase && modelCacheIsNonTrimmable && generationPrefixLength > 0 && hasExistingCache
    }

    #if DEBUG
        public static func _testShouldUseTwoPhasePrefill(
            canAttemptTwoPhase: Bool,
            modelCacheIsNonTrimmable: Bool,
            promptTokenCount: Int,
            stableTokenCount: Int,
            hasExistingCache: Bool
        ) -> Bool {
            shouldUseTwoPhasePrefill(
                canAttemptTwoPhase: canAttemptTwoPhase,
                modelCacheIsNonTrimmable: modelCacheIsNonTrimmable,
                promptTokenCount: promptTokenCount,
                stableTokenCount: stableTokenCount,
                hasExistingCache: hasExistingCache
            )
        }
    #endif

    public static func tokenizeMessages(
        container: ModelContainer,
        buildChat: @Sendable () -> [MLXLMCommon.Chat.Message],
        buildToolsSpec: @Sendable () -> [[String: any Sendable]]?
    ) async throws -> [Int] {
        try await container.perform { (context: MLXLMCommon.ModelContext) in
            let chat = preprocessImages(in: buildChat())
            let toolsSpec = buildToolsSpec()
            let fullInput = MLXLMCommon.UserInput(
                chat: chat,
                processing: .init(),
                tools: toolsSpec
            )
            let lmInput = try await context.processor.prepare(input: fullInput)
            return lmInput.text.tokens.asArray(Int.self)
        }
    }

    private static func computeTokenLogprob(
        logits: MLXArray,
        sampledTokenId: Int,
        k: Int,
        tokenizer: any Tokenizer
    ) -> TokenLogprobData {
        let m = max(logits, keepDims: true)
        let shifted = logits - m
        let lse = log(sum(exp(shifted), keepDims: true))
        let logProbs = shifted - lse
        eval(logProbs)
        let sampledLogprob = logProbs[sampledTokenId].item(Float.self)
        let topIndices = argSort(0 - logProbs, axis: -1).asArray(Int.self).prefix(k)
        let topEntries = topIndices.map { id in
            LogprobEntry(
                token: tokenizer.decode(tokenIds: [id]),
                logprob: logProbs[id].item(Float.self)
            )
        }
        return TokenLogprobData(
            token: tokenizer.decode(tokenIds: [sampledTokenId]),
            logprob: sampledLogprob,
            topLogprobs: Array(topEntries)
        )
    }

    // swiftlint:disable:next cyclomatic_complexity
    public static func prepareAndGenerate(
        container: ModelContainer,
        buildChat: @Sendable () -> [MLXLMCommon.Chat.Message],
        buildToolsSpec: @Sendable () -> [[String: any Sendable]]?,
        generation: GenerationParameters,
        runtime: RuntimeConfig,
        existingCache: [any KVCache]?,
        cachedTokens: [Int]?,
        draftContainer: ModelContainer? = nil,
        numDraftTokens: Int = 2,
        logprobChannel: LogprobSideChannel? = nil,
        wiredMemoryTicket: WiredMemoryTicket? = nil,
        additionalContext: [String: any Sendable]? = nil,
        cacheCoordinator: CacheCoordinator? = nil
    ) async throws -> (
        AsyncStream<MLXLMCommon.TokenGeneration>,
        any Tokenizer,
        [any KVCache],
        [Int],
        Task<Void, Never>,
        ToolCallFormat,
        [any KVCache]?,
        [Int]?,
        Int
    ) {
        nonisolated(unsafe) let capturedExistingCache = existingCache
        let capturedCachedTokens = cachedTokens
        let capturedAdditionalContext = additionalContext
        let result: ResultBox =
            try await container.perform { (context: MLXLMCommon.ModelContext) in
                let chat = preprocessImages(in: buildChat())
                let toolsSpec = buildToolsSpec()
                let parameters = runtime.makeParameters(
                    temperature: generation.temperature ?? 0.7,
                    maxTokens: generation.maxTokens,
                    topP: generation.topPOverride,
                    topK: generation.topKOverride,
                    minP: generation.minPOverride,
                    repetitionPenalty: generation.repetitionPenalty,
                    presencePenalty: generation.presencePenalty,
                    frequencyPenalty: generation.frequencyPenalty
                )
                let fullInput = MLXLMCommon.UserInput(
                    chat: chat,
                    processing: .init(),
                    tools: toolsSpec,
                    additionalContext: capturedAdditionalContext
                )
                let fullLMInput = try await context.processor.prepare(input: fullInput)
                let toolCallFormat = context.configuration.toolCallFormat ?? .json

                var contextWithEOS = context
                contextWithEOS.configuration.extraEOSTokens = context.configuration.extraEOSTokens.union([
                    "</end_of_turn>",
                    "<end_of_turn>",
                    "<|end|>",
                    "<eot>"
                ])

                let newPromptTokens = fullLMInput.text.tokens.asArray(Int.self)
                guard !newPromptTokens.isEmpty else {
                    throw NSError(
                        domain: "MLXGenerationEngine",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Tokenizer produced no tokens for the given input"]
                    )
                }

                let prefillID = signposter.makeSignpostID()
                let prefillState = signposter.beginInterval("prefill", id: prefillID, "\(newPromptTokens.count) tokens")

                var cache: [any KVCache]
                var effectiveInput = fullLMInput
                var capturedCommonPrefix = 0

                if
                    let existingCache = capturedExistingCache, let cachedTokens = capturedCachedTokens,
                    fullLMInput.image == nil,
                    fullLMInput.video == nil
                {
                    var commonPrefixLength = zip(newPromptTokens, cachedTokens).prefix(while: { $0 == $1 }).count

                    if commonPrefixLength == newPromptTokens.count, commonPrefixLength > 0 {
                        commonPrefixLength -= 1
                    }

                    let cacheOffset = effectiveCacheOffset(existingCache)
                    oslog
                        .debug(
                            "kvcache prefix match newPrompt=\(newPromptTokens.count) cached=\(cachedTokens.count) commonPrefix=\(commonPrefixLength) cacheOffset=\(cacheOffset)"
                        )
                    if commonPrefixLength > cacheOffset {
                        commonPrefixLength = cacheOffset
                    }

                    if commonPrefixLength < cacheOffset {
                        let trimCount = cacheOffset - commonPrefixLength
                        if canTrimPromptCache(existingCache) {
                            for layer in existingCache {
                                _ = layer.trim(trimCount)
                            }
                            cache = existingCache
                        } else {
                            cache = makePromptCache(model: context.model, parameters: parameters)
                            commonPrefixLength = 0
                        }
                    } else {
                        cache = existingCache
                    }

                    if
                        commonPrefixLength > 0,
                        commonPrefixLength < newPromptTokens.count,
                        !cache.isEmpty,
                        effectiveCacheOffset(cache) > 0
                    {
                        let newTokens = MLXArray(Array(newPromptTokens[commonPrefixLength...]))
                        effectiveInput = LMInput(
                            text: .init(tokens: newTokens),
                            image: fullLMInput.image,
                            video: fullLMInput.video
                        )
                    }

                    capturedCommonPrefix = commonPrefixLength
                } else {
                    cache = makePromptCache(model: context.model, parameters: parameters)
                }

                let canAttemptTwoPhase = fullLMInput.image == nil && fullLMInput.video == nil
                let modelCacheIsNonTrimmable: Bool = {
                    if let existingCache = capturedExistingCache {
                        return !canTrimPromptCache(existingCache)
                    }

                    let probe = makePromptCache(model: context.model, parameters: parameters)
                    return !canTrimPromptCache(probe)
                }()

                var stableTokenCount = newPromptTokens.count
                if canAttemptTwoPhase, modelCacheIsNonTrimmable {
                    let stableInput = MLXLMCommon.UserInput(
                        chat: chat,
                        processing: .init(),
                        tools: toolsSpec,
                        additionalContext: ["add_generation_prompt": false]
                    )
                    if let stableLMInput = try? await context.processor.prepare(input: stableInput) {
                        stableTokenCount = stableLMInput.text.tokens.asArray(Int.self).count
                    }
                }
                stableTokenCount = min(stableTokenCount, newPromptTokens.count)

                if
                    shouldUseTwoPhasePrefill(
                        canAttemptTwoPhase: canAttemptTwoPhase,
                        modelCacheIsNonTrimmable: modelCacheIsNonTrimmable,
                        promptTokenCount: newPromptTokens.count,
                        stableTokenCount: stableTokenCount,
                        hasExistingCache: capturedExistingCache != nil
                    )
                {
                    let currentOffset = effectiveCacheOffset(cache)
                    if currentOffset < stableTokenCount {
                        let stableSlice = Array(newPromptTokens[currentOffset ..< stableTokenCount])
                        let stableInput = LMInput(text: .init(tokens: MLXArray(stableSlice)[.newAxis]))
                        _ = try withError {
                            try TokenIterator(
                                input: stableInput,
                                model: contextWithEOS.model,
                                cache: cache,
                                parameters: parameters,
                                cacheCoordinator: cacheCoordinator
                            )
                        }
                    }

                    let snapshotCache = deepCopyCache(cache)
                    let snapshotTokens = Array(newPromptTokens[..<stableTokenCount])

                    let generationPrefixTokens = Array(newPromptTokens[stableTokenCount...])
                    let generationPrefixText = LMInput.Text(tokens: MLXArray(generationPrefixTokens)[.newAxis])
                    let generationPrefixOutput = contextWithEOS.model(
                        generationPrefixText,
                        cache: cache.isEmpty ? nil : cache,
                        state: nil
                    )

                    let arraysToEval = cache.flatMap(\.state)
                    if !arraysToEval.isEmpty {
                        await Task.yield()
                        eval(arraysToEval)
                    }

                    let sampler = parameters.sampler()
                    var processor = parameters.processor()
                    processor?.prompt(MLXArray(newPromptTokens))

                    var generationLogits = generationPrefixOutput.logits[0, -1, 0...]
                    generationLogits = processor?.process(logits: generationLogits) ?? generationLogits
                    let firstTokenArray = sampler.sample(logits: generationLogits)
                    processor?.didSample(token: firstTokenArray)
                    let firstToken = firstTokenArray.item(Int.self)

                    var stopTokenIDs: Set<Int> = contextWithEOS.configuration.eosTokenIds
                    if let tokenizerEOS = contextWithEOS.tokenizer.eosTokenId {
                        stopTokenIDs.insert(tokenizerEOS)
                    }
                    for token in contextWithEOS.configuration.extraEOSTokens {
                        if let tokenId = contextWithEOS.tokenizer.convertTokenToId(token) {
                            stopTokenIDs.insert(tokenId)
                        }
                    }

                    final class GenerationContext: @unchecked Sendable {
                        let model: any LanguageModel
                        let cache: [any KVCache]
                        let tokenizer: any Tokenizer
                        let stopTokenIDs: Set<Int>
                        var processor: (any LogitProcessor)?
                        let sampler: any LogitSampler
                        let promptTokenCount: Int
                        let maxTokens: Int?

                        init(
                            model: any LanguageModel,
                            cache: [any KVCache],
                            tokenizer: any Tokenizer,
                            stopTokenIDs: Set<Int>,
                            processor: (any LogitProcessor)?,
                            sampler: any LogitSampler,
                            promptTokenCount: Int,
                            maxTokens: Int?
                        ) {
                            self.model = model
                            self.cache = cache
                            self.tokenizer = tokenizer
                            self.stopTokenIDs = stopTokenIDs
                            self.processor = processor
                            self.sampler = sampler
                            self.promptTokenCount = promptTokenCount
                            self.maxTokens = maxTokens
                        }
                    }

                    let generationContext = GenerationContext(
                        model: contextWithEOS.model,
                        cache: cache,
                        tokenizer: contextWithEOS.tokenizer,
                        stopTokenIDs: stopTokenIDs,
                        processor: processor,
                        sampler: sampler,
                        promptTokenCount: newPromptTokens.count,
                        maxTokens: parameters.maxTokens
                    )

                    let (stream, continuation) = AsyncStream<MLXLMCommon.TokenGeneration>.makeStream()
                    signposter.endInterval("prefill", prefillState)

                    let capturedLogprobChannel = logprobChannel
                    let capturedTopLogprobs = generation.topLogprobs
                    let firstTokenIsStopForLogprob =
                        firstToken == contextWithEOS.tokenizer.unknownTokenId
                            || stopTokenIDs.contains(firstToken)
                    if !firstTokenIsStopForLogprob, let k = capturedTopLogprobs {
                        capturedLogprobChannel?.append(
                            computeTokenLogprob(
                                logits: generationLogits,
                                sampledTokenId: firstToken,
                                k: k,
                                tokenizer: contextWithEOS.tokenizer
                            )
                        )
                    }

                    let generationTask = Task {
                        let generationStart = Date.timeIntervalSinceReferenceDate
                        var generationTokenCount = 0
                        var currentToken = firstToken
                        var stopReason: MLXLMCommon.GenerateStopReason = .stop

                        let firstTokenIsStop =
                            currentToken == generationContext.tokenizer.unknownTokenId
                                || generationContext.stopTokenIDs.contains(currentToken)
                        if !firstTokenIsStop {
                            continuation.yield(.token(currentToken))
                            signposter.emitEvent("token", id: .exclusive)
                            generationTokenCount += 1
                        }

                        if !firstTokenIsStop {
                            while true {
                                if Task.isCancelled {
                                    stopReason = .cancelled
                                    break
                                }

                                if
                                    let maxTokens = generationContext.maxTokens,
                                    generationTokenCount >= maxTokens
                                {
                                    stopReason = .length
                                    break
                                }

                                let stepInput = MLXArray([currentToken])[.newAxis]
                                let stepLogits = generationContext.model(
                                    stepInput,
                                    cache: generationContext.cache.isEmpty ? nil : generationContext.cache
                                )

                                let stepArraysToEval = generationContext.cache.flatMap(\.state)
                                if !stepArraysToEval.isEmpty {
                                    await Task.yield()
                                    eval(stepArraysToEval)
                                }

                                var nextLogits = stepLogits[0, -1, 0...]
                                nextLogits = generationContext.processor?.process(logits: nextLogits) ?? nextLogits
                                let nextTokenArray = generationContext.sampler.sample(logits: nextLogits)
                                generationContext.processor?.didSample(token: nextTokenArray)
                                let nextToken = nextTokenArray.item(Int.self)

                                let isStop =
                                    nextToken == generationContext.tokenizer.unknownTokenId
                                        || generationContext.stopTokenIDs.contains(nextToken)
                                if isStop {
                                    stopReason = .stop
                                    break
                                }

                                if let k = capturedTopLogprobs {
                                    capturedLogprobChannel?.append(
                                        MLXGenerationEngine.computeTokenLogprob(
                                            logits: nextLogits,
                                            sampledTokenId: nextToken,
                                            k: k,
                                            tokenizer: generationContext.tokenizer
                                        )
                                    )
                                }

                                continuation.yield(.token(nextToken))
                                signposter.emitEvent("token", id: .exclusive)
                                generationTokenCount += 1
                                currentToken = nextToken
                            }
                        }

                        let generationTime = Date.timeIntervalSinceReferenceDate - generationStart
                        let info = MLXLMCommon.GenerateCompletionInfo(
                            promptTokenCount: generationContext.promptTokenCount,
                            generationTokenCount: generationTokenCount,
                            promptTime: 0,
                            generationTime: generationTime,
                            stopReason: stopReason
                        )
                        continuation.yield(.info(info))
                        continuation.finish()
                    }

                    continuation.onTermination = { @Sendable _ in
                        generationTask.cancel()
                    }

                    return ResultBox(
                        stream: stream,
                        tokenizer: contextWithEOS.tokenizer,
                        cache: CacheBox(cache),
                        promptTokens: newPromptTokens,
                        generationTask: generationTask,
                        toolCallFormat: toolCallFormat,
                        snapshotCache: CacheBox(snapshotCache),
                        snapshotTokens: snapshotTokens,
                        cachedTokenCount: capturedCommonPrefix
                    )
                }

                if let draftContainer, !modelCacheIsNonTrimmable {
                    let capturedNumDraftTokens = numDraftTokens
                    nonisolated(unsafe) let capturedFullLMInput = fullLMInput
                    let capturedContextWithEOS = contextWithEOS
                    let speculativeResult: ResultBox = try await draftContainer.perform { draftContext in
                        let speculativeStream = try MLXLMCommon.generateTokens(
                            input: capturedFullLMInput,
                            cache: nil,
                            parameters: parameters,
                            context: capturedContextWithEOS,
                            draftModel: draftContext.model,
                            numDraftTokens: capturedNumDraftTokens
                        )
                        let (proxyStream, proxyContinuation) = AsyncStream<MLXLMCommon.TokenGeneration>.makeStream()
                        let forwardingTask = Task<Void, Never> {
                            for await event in speculativeStream {
                                if Task.isCancelled { break }
                                proxyContinuation.yield(event)
                            }
                            proxyContinuation.finish()
                        }
                        proxyContinuation.onTermination = { @Sendable _ in forwardingTask.cancel() }
                        signposter.endInterval("prefill", prefillState)
                        return ResultBox(
                            stream: proxyStream,
                            tokenizer: capturedContextWithEOS.tokenizer,
                            cache: CacheBox(makePromptCache(
                                model: capturedContextWithEOS.model,
                                parameters: parameters
                            )),
                            promptTokens: newPromptTokens,
                            generationTask: forwardingTask,
                            toolCallFormat: toolCallFormat,
                            snapshotCache: nil,
                            snapshotTokens: nil,
                            cachedTokenCount: 0
                        )
                    }
                    return speculativeResult
                }

                // TokenIterator.convertToToken already slices to last-position logits
                // (`logits[0..., -1, 0...]` in Evaluate.swift). No app-layer skip-logit
                // optimization is needed; Phase 4.2 verified and closed.
                let iterator = try withError {
                    try TokenIterator(
                        input: effectiveInput,
                        model: contextWithEOS.model,
                        cache: cache,
                        parameters: parameters,
                        cacheCoordinator: cacheCoordinator
                    )
                }

                let arraysToEval = cache.flatMap(\.state)
                if !arraysToEval.isEmpty {
                    await Task.yield()
                    eval(arraysToEval)
                }

                let (stream, generationTask) = MLXLMCommon.generateTokenTask(
                    promptTokenCount: newPromptTokens.count,
                    modelConfiguration: contextWithEOS.configuration,
                    tokenizer: contextWithEOS.tokenizer,
                    iterator: iterator,
                    wiredMemoryTicket: wiredMemoryTicket
                )
                signposter.endInterval("prefill", prefillState)

                return ResultBox(
                    stream: stream,
                    tokenizer: contextWithEOS.tokenizer,
                    cache: CacheBox(cache),
                    promptTokens: newPromptTokens,
                    generationTask: generationTask,
                    toolCallFormat: toolCallFormat,
                    snapshotCache: nil,
                    snapshotTokens: nil,
                    cachedTokenCount: capturedCommonPrefix
                )
            }

        return (
            result.stream, result.tokenizer, result.cache.cache, result.promptTokens,
            result.generationTask, result.toolCallFormat, result.snapshotCache?.cache,
            result.snapshotTokens, result.cachedTokenCount
        )
    }
}
