import CoreImage
import Foundation
import MLX
import MLXLLM
@preconcurrency import MLXLMCommon
import Tokenizers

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

    private final class CacheBox: @unchecked Sendable {
        let cache: [any KVCache]

        init(_ cache: [any KVCache]) {
            self.cache = cache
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
                case .ciImage(let image):
                    return MLXLMCommon.UserInput.Image.ciImage(downscaleIfNeeded(image))
                default:
                    return inputImage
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

    public static func prepareAndGenerate(
        container: ModelContainer,
        buildChat: @Sendable () -> [MLXLMCommon.Chat.Message],
        buildToolsSpec: @Sendable () -> [[String: any Sendable]]?,
        generation: GenerationParameters,
        runtime: RuntimeConfig,
        existingCache: [any KVCache]?,
        cachedTokens: [Int]?
    ) async throws -> (AsyncStream<MLXLMCommon.TokenGeneration>, any Tokenizer, [any KVCache], [Int], Task<Void, Never>) {
        let result: (AsyncStream<MLXLMCommon.TokenGeneration>, any Tokenizer, CacheBox, [Int], Task<Void, Never>) =
            try await container.perform { (context: MLXLMCommon.ModelContext) in
                let chat = preprocessImages(in: buildChat())
                let parameters = runtime.makeParameters(
                    temperature: generation.temperature ?? 0.7,
                    maxTokens: generation.maxTokens,
                    topP: generation.topPOverride,
                    repetitionPenalty: generation.repetitionPenalty
                )
                let fullInput = MLXLMCommon.UserInput(
                    chat: chat,
                    processing: .init(),
                    tools: buildToolsSpec()
                )
                let fullLMInput = try await context.processor.prepare(input: fullInput)

                var contextWithEOS = context
                contextWithEOS.configuration.extraEOSTokens = context.configuration.extraEOSTokens.union([
                    "</end_of_turn>",
                    "<end_of_turn>",
                    "<|end|>",
                    "<eot>",
                ])

                let newPromptTokens = fullLMInput.text.tokens.asArray(Int.self)
                guard !newPromptTokens.isEmpty else {
                    throw NSError(
                        domain: "MLXGenerationEngine",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Tokenizer produced no tokens for the given input"]
                    )
                }

                var cache: [any KVCache]
                var effectiveInput = fullLMInput

                if let existingCache, let cachedTokens,
                   fullLMInput.image == nil,
                   fullLMInput.video == nil
                {
                    var commonPrefixLength = zip(newPromptTokens, cachedTokens).prefix(while: { $0 == $1 }).count

                    if commonPrefixLength == newPromptTokens.count, commonPrefixLength > 0 {
                        commonPrefixLength -= 1
                    }

                    let cacheOffset = effectiveCacheOffset(existingCache)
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

                    if commonPrefixLength > 0,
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
                } else {
                    cache = makePromptCache(model: context.model, parameters: parameters)
                }

                let iterator = try withError {
                    try TokenIterator(
                        input: effectiveInput,
                        model: contextWithEOS.model,
                        cache: cache,
                        parameters: parameters
                    )
                }

                let arraysToEval = cache.flatMap(\.state)
                if !arraysToEval.isEmpty {
                    eval(arraysToEval)
                }

                let (stream, generationTask) = MLXLMCommon.generateTokenTask(
                    promptTokenCount: newPromptTokens.count,
                    modelConfiguration: contextWithEOS.configuration,
                    tokenizer: contextWithEOS.tokenizer,
                    iterator: iterator
                )

                return (stream, contextWithEOS.tokenizer, CacheBox(cache), newPromptTokens, generationTask)
            }

        return (result.0, result.1, result.2.cache, result.3, result.4)
    }
}
