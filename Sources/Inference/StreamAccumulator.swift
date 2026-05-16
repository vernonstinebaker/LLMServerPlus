import Foundation
import LLMServerModels
import MLX
import MLXLMCommon

public struct StreamAccumulator: AsyncSequence, Sendable {
    public typealias Element = ModelRuntimeEvent

    static let replacementCharacter: Character = "\u{FFFD}"
    static let cacheClearInterval = 32

    private let events: AsyncStream<TokenGeneration>
    private let tokenizer: any Tokenizer
    private let stopSequences: [String]
    private let hasTools: Bool
    private let toolCallFormat: ToolCallFormat
    private let toolsSpec: [[String: any Sendable]]?
    private let promptTokenCount: Int
    private let cachedTokenCount: Int
    private let generationTask: Task<Void, Never>?
    private let progressTracker: any InferenceProgress
    private let clearCache: @Sendable () -> Void
    private let logprobChannel: LogprobSideChannel?
    private let preInjectedReasoningTag: String?

    public static func accumulate(
        events: AsyncStream<TokenGeneration>,
        tokenizer: any Tokenizer,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition]?,
        toolCallFormat: ToolCallFormat = .json,
        toolsSpec: [[String: any Sendable]]? = nil,
        promptTokenCount: Int = 0,
        cachedTokenCount: Int = 0,
        generationTask: Task<Void, Never>? = nil,
        progressTracker: any InferenceProgress = NullInferenceProgress(),
        clearCache: @escaping @Sendable () -> Void = { Memory.clearCache() },
        logprobChannel: LogprobSideChannel? = nil,
        preInjectedReasoningTag: String? = nil
    ) -> StreamAccumulator {
        StreamAccumulator(
            events: events,
            tokenizer: tokenizer,
            stopSequences: stopSequences,
            tools: tools,
            toolCallFormat: toolCallFormat,
            toolsSpec: toolsSpec,
            promptTokenCount: promptTokenCount,
            cachedTokenCount: cachedTokenCount,
            generationTask: generationTask,
            progressTracker: progressTracker,
            clearCache: clearCache,
            logprobChannel: logprobChannel,
            preInjectedReasoningTag: preInjectedReasoningTag
        )
    }

    public func asAsyncThrowingStream() -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let accumulator = self
        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        let task = Task {
            for await event in accumulator {
                continuation.yield(event)
            }
            continuation.finish()
        }
        continuation.onTermination = { @Sendable _ in task.cancel() }
        return stream
    }

    public func makeAsyncIterator() -> Iterator {
        Iterator(
            eventIterator: events.makeAsyncIterator(),
            tokenizer: tokenizer,
            stopSequences: stopSequences,
            hasTools: hasTools,
            toolCallFormat: toolCallFormat,
            toolsSpec: toolsSpec,
            promptTokenCount: promptTokenCount,
            cachedTokenCount: cachedTokenCount,
            generationTask: generationTask,
            progressTracker: progressTracker,
            clearCache: clearCache,
            logprobChannel: logprobChannel,
            preInjectedReasoningTag: preInjectedReasoningTag
        )
    }

    public struct Iterator: AsyncIteratorProtocol {
        private static let decodeContextSize = 8
        private static let loopWindowSize = 32

        private var eventIterator: AsyncStream<TokenGeneration>.AsyncIterator
        private let tokenizer: any Tokenizer
        private let stopSequences: [String]
        private let processor: ToolCallProcessor?
        private let promptTokenCount: Int
        private let generationTask: Task<Void, Never>?
        private let progressTracker: any InferenceProgress
        private let clearCache: @Sendable () -> Void

        private var rollingBuffer = ""
        private var bufferStartOffset = 0
        private var emittedCount = 0
        private var generatedTokenIds: [Int] = []
        private var decodeContextIds: [Int] = []
        private var tokensSinceLastClear = 0
        private var stableDecodedSoFar = ""
        private var finished = false
        private var pendingEvents: [ModelRuntimeEvent] = []
        private var reasoningDetector: ReasoningDetection
        private let logprobChannel: LogprobSideChannel?

        private let maxStopLength: Int
        private let checksStops: Bool
        private let cachedTokenCount: Int
        init(
            eventIterator: AsyncStream<TokenGeneration>.AsyncIterator,
            tokenizer: any Tokenizer,
            stopSequences: [String],
            hasTools: Bool,
            toolCallFormat: ToolCallFormat,
            toolsSpec: [[String: any Sendable]]?,
            promptTokenCount: Int = 0,
            cachedTokenCount: Int = 0,
            generationTask: Task<Void, Never>?,
            progressTracker: any InferenceProgress = NullInferenceProgress(),
            clearCache: @escaping @Sendable () -> Void = { Memory.clearCache() },
            logprobChannel: LogprobSideChannel? = nil,
            preInjectedReasoningTag: String? = nil
        ) {
            self.eventIterator = eventIterator
            self.tokenizer = tokenizer
            self.stopSequences = stopSequences
            if hasTools {
                processor = ToolCallProcessor(format: toolCallFormat, tools: toolsSpec)
            } else {
                processor = nil
            }
            self.promptTokenCount = promptTokenCount
            self.cachedTokenCount = cachedTokenCount
            self.generationTask = generationTask
            self.progressTracker = progressTracker
            self.clearCache = clearCache
            self.logprobChannel = logprobChannel
            if let tag = preInjectedReasoningTag {
                reasoningDetector = ReasoningDetection(preInjectedTag: tag)
            } else {
                reasoningDetector = ReasoningDetection()
            }
            maxStopLength = stopSequences.map(\.count).max() ?? 0
            checksStops = !stopSequences.isEmpty
        }

        // swiftlint:disable:next cyclomatic_complexity
        public mutating func next() async -> ModelRuntimeEvent? {
            if !pendingEvents.isEmpty {
                return pendingEvents.removeFirst()
            }

            if finished {
                return nil
            }

            while true {
                if Task.isCancelled {
                    await finish(cancelled: true)
                    return nil
                }

                if !pendingEvents.isEmpty {
                    return pendingEvents.removeFirst()
                }

                guard let event = await eventIterator.next() else {
                    await finish(cancelled: false)
                    return pendingEvents.isEmpty ? nil : pendingEvents.removeFirst()
                }

                if event.info != nil {
                    continue
                }

                guard let tokenId = event.token else {
                    continue
                }

                if generatedTokenIds.isEmpty {
                    await progressTracker.prefillDidFinish()
                }

                generatedTokenIds.append(tokenId)

                if let data = logprobChannel?[generatedTokenIds.count - 1] {
                    pendingEvents.append(.tokenLogprobs(data))
                }

                let window = Self.loopWindowSize
                if generatedTokenIds.count >= 2 * window {
                    let tail = Array(generatedTokenIds.suffix(window))
                    let preceding = Array(generatedTokenIds.suffix(2 * window).prefix(window))
                    if tail == preceding {
                        await finish(cancelled: false, loopDetected: true)
                        return pendingEvents.isEmpty ? nil : pendingEvents.removeFirst()
                    }
                }

                let contextWithNew = decodeContextIds + [tokenId]
                let decodedWithNew = tokenizer.decode(tokenIds: contextWithNew)
                let contextDecoded = decodeContextIds.isEmpty ? "" : tokenizer.decode(tokenIds: decodeContextIds)
                let stableContext = trimReplacementTail(contextDecoded)
                let stableDecoded = trimReplacementTail(decodedWithNew)
                let token = delta(from: stableContext, to: stableDecoded)

                decodeContextIds.append(tokenId)
                if decodeContextIds.count > Self.decodeContextSize {
                    decodeContextIds.removeFirst()
                }

                guard !token.isEmpty else {
                    stableDecodedSoFar = stableDecoded
                    continue
                }

                stableDecodedSoFar += token
                tokensSinceLastClear += 1
                if tokensSinceLastClear >= StreamAccumulator.cacheClearInterval {
                    tokensSinceLastClear = 0
                    clearCache()
                }

                rollingBuffer += token

                if rollingBuffer.count > 10000 {
                    let removeCount = rollingBuffer.count - 5000
                    rollingBuffer.removeFirst(removeCount)
                    bufferStartOffset += removeCount
                }

                if let processor {
                    let visible = processor.processChunk(token)
                    if !processor.toolCalls.isEmpty {
                        await progressTracker.prefillDidFinish()
                        generationTask?.cancel()
                        finished = true
                        pendingEvents.append(contentsOf: processor.toolCalls.map { toolCall in
                            .toolInvocation(
                                name: toolCall.function.name,
                                argsJSON: serializeArguments(toolCall.function.arguments)
                            )
                        })
                        return pendingEvents.removeFirst()
                    }

                    guard let visible, !visible.isEmpty else {
                        continue
                    }

                    if checksStops {
                        if let (event, needsFinish) = processWithStopCheck(token: visible) {
                            if needsFinish { await progressTracker.prefillDidFinish() }
                            if case let .tokens(text) = event {
                                pendingEvents += reasoningDetector.feed(text).compactMap(\.runtimeEvent)
                            } else {
                                pendingEvents.append(event)
                            }
                            if !pendingEvents.isEmpty { return pendingEvents.removeFirst() }
                        }
                        continue
                    }

                    emittedCount += visible.count
                    pendingEvents += reasoningDetector.feed(visible).compactMap(\.runtimeEvent)
                    if !pendingEvents.isEmpty { return pendingEvents.removeFirst() }
                    continue
                }

                if checksStops {
                    if let (event, needsFinish) = processWithStopCheck(token: token) {
                        if needsFinish { await progressTracker.prefillDidFinish() }
                        if case let .tokens(text) = event {
                            pendingEvents += reasoningDetector.feed(text).compactMap(\.runtimeEvent)
                        } else {
                            pendingEvents.append(event)
                        }
                        if !pendingEvents.isEmpty { return pendingEvents.removeFirst() }
                    }
                    continue
                }

                emittedCount += token.count
                pendingEvents += reasoningDetector.feed(token).compactMap(\.runtimeEvent)
                if !pendingEvents.isEmpty { return pendingEvents.removeFirst() }
            }
        }

        private mutating func processWithStopCheck(token: String) -> (ModelRuntimeEvent, Bool)? {
            let checkLength = maxStopLength + token.count + 1
            let searchStart = rollingBuffer.index(
                rollingBuffer.endIndex,
                offsetBy: -checkLength,
                limitedBy: rollingBuffer.startIndex
            ) ?? rollingBuffer.startIndex
            let searchRange = searchStart ..< rollingBuffer.endIndex

            if
                let match = stopSequences.compactMap({ sequence -> (String, Range<String.Index>)? in
                    guard let range = rollingBuffer.range(of: sequence, range: searchRange) else { return nil }
                    return (sequence, range)
                }).min(by: { $0.1.lowerBound < $1.1.lowerBound })
            {
                let stopRange = match.1
                let stopLocalIndex = rollingBuffer.distance(from: rollingBuffer.startIndex, to: stopRange.lowerBound)
                let stopGlobalIndex = bufferStartOffset + stopLocalIndex

                generationTask?.cancel()
                finished = true

                if let processor {
                    processor.processEOS()
                    if !processor.toolCalls.isEmpty {
                        pendingEvents.append(contentsOf: processor.toolCalls.map { toolCall in
                            .toolInvocation(
                                name: toolCall.function.name,
                                argsJSON: serializeArguments(toolCall.function.arguments)
                            )
                        })
                        return (pendingEvents.removeFirst(), true)
                    }
                }

                if stopGlobalIndex > emittedCount {
                    let yieldGlobalStart = Swift.max(emittedCount, bufferStartOffset)
                    let yieldGlobalEnd = stopGlobalIndex
                    if let content = slice(globalStart: yieldGlobalStart, globalEnd: yieldGlobalEnd), !content.isEmpty {
                        return (.tokens(content), false)
                    }
                }

                return nil
            }

            let safeEnd = rollingBuffer.count - (maxStopLength - 1)
            let safeGlobalEnd = bufferStartOffset + safeEnd
            if
                safeGlobalEnd > emittedCount,
                safeEnd > 0,
                let content = slice(globalStart: Swift.max(emittedCount, bufferStartOffset), globalEnd: safeGlobalEnd),
                !content.isEmpty
            {
                emittedCount += content.count
                return (.tokens(content), false)
            }

            return nil
        }

        private mutating func finish(cancelled: Bool, loopDetected: Bool = false) async {
            guard !finished else {
                return
            }

            finished = true

            if cancelled {
                await progressTracker.prefillDidFinish()
                generationTask?.cancel()
                return
            }

            await progressTracker.prefillDidFinish()

            if checksStops, emittedCount < bufferStartOffset + rollingBuffer.count {
                let yieldStart = Swift.max(emittedCount, bufferStartOffset)
                let yieldEnd = bufferStartOffset + rollingBuffer.count
                if let content = slice(globalStart: yieldStart, globalEnd: yieldEnd), !content.isEmpty {
                    pendingEvents += reasoningDetector.feed(content).compactMap(\.runtimeEvent)
                }
            }

            if let processor {
                processor.processEOS()
                if !processor.toolCalls.isEmpty {
                    pendingEvents.append(contentsOf: processor.toolCalls.map { toolCall in
                        .toolInvocation(
                            name: toolCall.function.name,
                            argsJSON: serializeArguments(toolCall.function.arguments)
                        )
                    })
                }
            }

            pendingEvents += reasoningDetector.flush().compactMap(\.runtimeEvent)

            pendingEvents.append(.usage(
                promptTokens: promptTokenCount,
                completionTokens: generatedTokenIds.count,
                cachedTokens: cachedTokenCount,
                loopDetected: loopDetected
            ))

            if let generationTask {
                await generationTask.value
            }
        }

        private func slice(globalStart: Int, globalEnd: Int) -> String? {
            guard globalStart < globalEnd else { return nil }

            let localStart = globalStart - bufferStartOffset
            let localEnd = globalEnd - bufferStartOffset
            guard localStart >= 0, localEnd <= rollingBuffer.count else { return nil }

            let startIndex = rollingBuffer.index(rollingBuffer.startIndex, offsetBy: localStart)
            let endIndex = rollingBuffer.index(rollingBuffer.startIndex, offsetBy: localEnd)
            return String(rollingBuffer[startIndex ..< endIndex])
        }

        private func trimReplacementTail(_ text: String) -> String {
            var trimmed = text
            while trimmed.last == StreamAccumulator.replacementCharacter {
                trimmed.removeLast()
            }
            return trimmed
        }

        private func delta(from old: String, to new: String) -> String {
            let prefixLength = commonPrefixLength(old, new)
            guard prefixLength < new.count else {
                return ""
            }
            let index = new.index(new.startIndex, offsetBy: prefixLength)
            return String(new[index...])
        }

        private func commonPrefixLength(_ lhs: String, _ rhs: String) -> Int {
            var count = 0
            var left = lhs.startIndex
            var right = rhs.startIndex
            while left < lhs.endIndex, right < rhs.endIndex, lhs[left] == rhs[right] {
                count += 1
                left = lhs.index(after: left)
                right = rhs.index(after: right)
            }
            return count
        }

        private func serializeArguments(_ arguments: [String: MLXLMCommon.JSONValue]) -> String {
            let anyDict = arguments.mapValues(\.anyValue)
            guard
                let data = try? JSONSerialization.data(withJSONObject: anyDict),
                let json = String(data: data, encoding: .utf8) else
            {
                return "{}"
            }
            return json
        }
    }

    private init(
        events: AsyncStream<TokenGeneration>,
        tokenizer: any Tokenizer,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition]?,
        toolCallFormat: ToolCallFormat = .json,
        toolsSpec: [[String: any Sendable]]? = nil,
        promptTokenCount: Int = 0,
        cachedTokenCount: Int = 0,
        generationTask: Task<Void, Never>?,
        progressTracker: any InferenceProgress = NullInferenceProgress(),
        clearCache: @escaping @Sendable () -> Void = { Memory.clearCache() },
        logprobChannel: LogprobSideChannel? = nil,
        preInjectedReasoningTag: String? = nil
    ) {
        self.events = events
        self.tokenizer = tokenizer
        self.stopSequences = stopSequences
        hasTools = !(tools?.isEmpty ?? true)
        self.toolCallFormat = toolCallFormat
        self.toolsSpec = toolsSpec
        self.promptTokenCount = promptTokenCount
        self.cachedTokenCount = cachedTokenCount
        self.generationTask = generationTask
        self.progressTracker = progressTracker
        self.clearCache = clearCache
        self.logprobChannel = logprobChannel
        self.preInjectedReasoningTag = preInjectedReasoningTag
    }
}
