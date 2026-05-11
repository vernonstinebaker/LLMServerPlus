import Foundation
import Inference
import LLMServerModels
import MLXLMCommon
import Testing

private final class StubTokenizer: MLXLMCommon.Tokenizer, @unchecked Sendable {
    private let decodeMap: [String: String]

    init(decodeMap: [String: String] = [:]) {
        self.decodeMap = decodeMap
    }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        text.unicodeScalars.map { Int($0.value) }
    }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        let key = tokenIds.map(String.init).joined(separator: ",")
        if let mapped = decodeMap[key] { return mapped }
        return tokenIds.map { id in
            guard id >= 32, id <= 126, let scalar = Unicode.Scalar(id) else { return " " }
            return String(scalar)
        }.joined()
    }

    func convertTokenToId(_ token: String) -> Int? {
        token.unicodeScalars.first.map { Int($0.value) }
    }

    func convertIdToToken(_ id: Int) -> String? {
        guard id >= 32, id <= 126, let scalar = Unicode.Scalar(id) else { return nil }
        return String(scalar)
    }

    var bosToken: String? {
        nil
    }

    var eosToken: String? {
        nil
    }

    var unknownToken: String? {
        nil
    }

    func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        []
    }
}

private final class SpyInferenceProgress: InferenceProgress, @unchecked Sendable {
    var prefillStartCount = 0
    var prefillFinishCount = 0
    var lastTokenCount: Int?

    func prefillWillStart(tokenCount: Int) async {
        prefillStartCount += 1
        lastTokenCount = tokenCount
    }

    func prefillDidFinish() async {
        prefillFinishCount += 1
    }
}

struct StreamAccumulatorTests {
    private let noopClearCache: @Sendable () -> Void = {}

    private var tokenizer: StubTokenizer {
        StubTokenizer()
    }

    private func makeAccumulator(
        events: AsyncStream<TokenGeneration>,
        tokenizer: any Tokenizer,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition]?,
        toolCallFormat: ToolCallFormat = .json,
        progressTracker: any InferenceProgress = NullInferenceProgress(),
        clearCache: (@Sendable () -> Void)? = nil,
        logprobChannel: LogprobSideChannel? = nil
    ) -> StreamAccumulator {
        StreamAccumulator.accumulate(
            events: events,
            tokenizer: tokenizer,
            stopSequences: stopSequences,
            tools: tools,
            toolCallFormat: toolCallFormat,
            toolsSpec: tools?.map(tokenizerToolSpec),
            progressTracker: progressTracker,
            clearCache: clearCache ?? noopClearCache,
            logprobChannel: logprobChannel
        )
    }

    private func tokenizerToolSpec(_ tool: OpenAIModels.ToolDefinition) -> [String: any Sendable] {
        var functionSpec: [String: any Sendable] = [
            "name": tool.function.name
        ]

        if let description = tool.function.description {
            functionSpec["description"] = description
        }

        return [
            "type": tool.type,
            "function": functionSpec
        ]
    }

    private func coalesce(_ events: [ModelRuntimeEvent]) -> [ModelRuntimeEvent] {
        var result: [ModelRuntimeEvent] = []
        for event in events {
            switch (result.last, event) {
            case let (.tokens(existing)?, .tokens(next)):
                result[result.count - 1] = .tokens(existing + next)
            case let (.reasoning(existing)?, .reasoning(next)):
                result[result.count - 1] = .reasoning(existing + next)
            default:
                result.append(event)
            }
        }
        return result
    }

    private func makeTokenStream(_ events: [TokenGeneration]) -> AsyncStream<TokenGeneration> {
        AsyncStream { continuation in
            for event in events {
                continuation.yield(event)
            }
            continuation.finish()
        }
    }

    private func drainTokens<S: AsyncSequence>(_ stream: S) async throws -> String
        where S.Element == ModelRuntimeEvent
    {
        var text = ""
        for try await event in stream {
            if case let .tokens(chunk) = event { text += chunk }
        }
        return text
    }

    @Test("emits decoded text for tokens")
    func emitsDecodedText() async throws {
        let stream = makeTokenStream([.token(72), .token(73)])
        let text = try await drainTokens(makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: nil
        ))
        #expect(text == "HI")
    }

    @Test("stop sequence truncates output")
    func stopSequenceTruncates() async throws {
        let stream = makeTokenStream([65, 66, 67, 68].map(TokenGeneration.token))
        let text = try await drainTokens(makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: ["BC"],
            tools: nil
        ))
        #expect(text == "A")
    }

    @Test("tool detection emits tool invocation")
    func detectsToolInvocation() async {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "get_weather", parameters: .object([:])))
        let json = #"<tool_call>{"name":"get_weather","arguments":{"city":"SF"}}</tool_call>"#
        let events = makeAccumulator(
            events: makeTokenStream(json.unicodeScalars.map { .token(Int($0.value)) }),
            tokenizer: tokenizer,
            stopSequences: [],
            tools: [tool]
        )
        var invocation: (String, String)?
        for await event in events {
            if case let .toolInvocation(name, args) = event { invocation = (name, args) }
        }
        #expect(invocation?.0 == "get_weather")
        #expect(invocation?.1.contains("SF") == true)
    }

    @Test("prefill progress clears after first token")
    func prefillProgressClears() async throws {
        let tracker = InferenceProgressManager()
        await MainActor.run { tracker.prefillWillStart(tokenCount: 5) }
        _ = try await drainTokens(makeAccumulator(
            events: makeTokenStream([.token(65)]),
            tokenizer: tokenizer,
            stopSequences: [],
            tools: nil,
            progressTracker: tracker
        ))
        try await Task.sleep(for: .milliseconds(50))
        let value = await MainActor.run { tracker.prefillTokenCount }
        #expect(value == nil)
    }

    @Test("buffers overlapping partial stop sequence until resolved")
    func buffersPartialStopSequence() async throws {
        let stream = makeTokenStream([83, 84, 79, 80, 33].map(TokenGeneration.token))
        let text = try await drainTokens(makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: ["STOP"],
            tools: nil
        ))
        #expect(text.isEmpty)
    }

    @Test("does not emit replacement character while utf8 sequence is incomplete")
    func buffersReplacementCharacterTail() async throws {
        let tokenizer = StubTokenizer(decodeMap: [
            "1": "A\u{FFFD}",
            "1,2": "Aé"
        ])
        let stream = makeTokenStream([.token(1), .token(2)])
        let text = try await drainTokens(makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: nil
        ))
        #expect(text == "Aé")
    }

    @Test("incremental decode uses bounded context instead of full generated sequence")
    func incrementalDecodeUsesBoundedContext() async throws {
        let tokenizer = StubTokenizer(decodeMap: [
            "1": "A",
            "1,2": "AB",
            "1,2,3": "ABC",
            "1,2,3,4": "ABCD",
            "1,2,3,4,5": "ABCDE",
            "1,2,3,4,5,6": "ABCDEF",
            "1,2,3,4,5,6,7": "ABCDEFG",
            "1,2,3,4,5,6,7,8": "ABCDEFGH",
            "1,2,3,4,5,6,7,8,9": "ABCDEFGHI"
        ])
        let stream = makeTokenStream((1 ... 9).map(TokenGeneration.token))
        let text = try await drainTokens(makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: nil
        ))
        #expect(text == "ABCDEFGHI")
    }

    @Test("clears MLX cache periodically during long generation")
    func clearsCachePeriodicallyDuringGeneration() async throws {
        let stream = makeTokenStream((1 ... 65).map(TokenGeneration.token))
        let clearCounter = LockedCounter()

        _ = try await drainTokens(makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: nil,
            clearCache: { clearCounter.increment() }
        ))

        #expect(clearCounter.value == 2)
    }

    @Test("injected progress tracker receives prefillDidFinish on first token")
    func injectedTrackerReceivesFinishOnFirstToken() async throws {
        let spy = SpyInferenceProgress()
        let stream = makeTokenStream([.token(65), .token(66)])
        _ = try await drainTokens(makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: nil,
            progressTracker: spy
        ))
        #expect(spy.prefillFinishCount >= 1)
    }

    @Test("injected progress tracker receives prefillDidFinish on tool invocation via stop")
    func injectedTrackerFinishOnToolStop() async {
        let spy = SpyInferenceProgress()
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "lookup", parameters: .object([:])))
        let json = #"{"function":{"name":"lookup","arguments":{}}}</function>"#
        let stream = makeTokenStream(json.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: ["</function>"],
            tools: [tool],
            progressTracker: spy
        )
        for await _ in events {}
        #expect(spy.prefillFinishCount >= 1)
    }

    @Test("GLM XML tool call without braces emits toolInvocation")
    func glmXMLToolCallNoStopSequences() async {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "web_search", parameters: .object([:])))
        let xml = "<tool_call>web_search<arg_key>query</arg_key><arg_value>swift concurrency</arg_value></tool_call>"
        let stream = makeTokenStream(xml.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: [tool],
            toolCallFormat: .glm4
        )
        var invocation: (String, String)?
        for await event in events {
            if case let .toolInvocation(name, args) = event { invocation = (name, args) }
        }
        #expect(invocation?.0 == "web_search")
        #expect(invocation?.1.contains("query") == true)
    }

    @Test("GLM XML tool call without braces does not leak tokens")
    func glmXMLToolCallDoesNotLeakTokens() async {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "web_search", parameters: .object([:])))
        let xml = "<tool_call>web_search<arg_key>query</arg_key><arg_value>swift concurrency</arg_value></tool_call>"
        let stream = makeTokenStream(xml.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: [tool],
            toolCallFormat: .glm4
        )
        var tokenText = ""
        for await event in events {
            if case let .tokens(chunk) = event { tokenText += chunk }
        }
        #expect(tokenText.isEmpty)
    }

    @Test("XML function tool call emits toolInvocation")
    func xmlFunctionToolCallEmitsInvocation() async {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "search_graph", parameters: .object([:])))
        let xml = """
        <tool_call><function=search_graph><parameter=query>
        swift
        </parameter></function></tool_call>
        """
        let stream = makeTokenStream(xml.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: [tool],
            toolCallFormat: .xmlFunction
        )
        var invocation: (String, String)?
        for await event in events {
            if case let .toolInvocation(name, args) = event { invocation = (name, args) }
        }
        #expect(invocation?.0 == "search_graph")
        #expect(invocation?.1.contains("swift") == true)
    }

    @Test("masking tool_call block emits toolInvocation on finish")
    func maskingToolCallBlockEmitsInvocation() async {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "search", parameters: .object([:])))
        let xml = #"<tool_call>{"name":"search","arguments":{"q":"hello"}}</tool_call>"#
        let stream = makeTokenStream(xml.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: ["</tool_call>"],
            tools: [tool]
        )
        var invocations: [(String, String)] = []
        for await event in events {
            if case let .toolInvocation(name, args) = event { invocations.append((name, args)) }
        }
        #expect(invocations.count >= 1)
        guard let first = invocations.first else {
            Issue.record("Expected at least one tool invocation")
            return
        }
        #expect(first.0 == "search")
    }

    @Test("multiple tool calls stop after the first parsed tool invocation")
    func multipleToolCallsStopAfterFirstInvocation() async {
        let tools = [
            OpenAIModels.ToolDefinition(function: .init(name: "search", parameters: .object([:]))),
            OpenAIModels.ToolDefinition(function: .init(name: "lookup_weather", parameters: .object([:])))
        ]
        let json = #"<tool_call>{"name":"search","arguments":{"q":"swift"}}</tool_call><tool_call>{"name":"lookup_weather","arguments":{"city":"SF"}}</tool_call>"#
        let stream = makeTokenStream(json.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: ["</tool_call>"],
            tools: tools
        )
        var invocations: [(String, String)] = []
        var tokenText = ""
        for await event in events {
            switch event {
            case let .toolInvocation(name, args):
                invocations.append((name, args))
            case let .tokens(text):
                tokenText += text
            case .reasoning, .usage, .tokenLogprobs:
                break
            }
        }
        #expect(invocations.count == 1)
        guard invocations.count == 1 else {
            Issue.record("Expected one tool invocation before stream termination")
            return
        }
        #expect(invocations[0].0 == "search")
        #expect(invocations[0].1.contains("swift"))
        #expect(tokenText.isEmpty)
    }

    @Test("think tag emits reasoning event not tokens")
    func thinkTagEmitsReasoning() async {
        let input = "<think>some reasoning</think>"
        let stream = makeTokenStream(input.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil)
        var reasoning = ""
        var tokens = ""
        for await event in events {
            switch event {
            case let .tokens(t): tokens += t
            case let .reasoning(r): reasoning += r
            case .toolInvocation: break
            case .usage: break
            case .tokenLogprobs: break
            }
        }
        #expect(reasoning == "some reasoning")
        #expect(tokens.isEmpty)
    }

    @Test("thinking tag emits reasoning event not tokens")
    func thinkingTagEmitsReasoning() async {
        let input = "<thinking>deep thought</thinking>"
        let stream = makeTokenStream(input.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil)
        var reasoning = ""
        for await event in events {
            if case let .reasoning(r) = event { reasoning += r }
        }
        #expect(reasoning == "deep thought")
    }

    @Test("content before and after reasoning block stays as tokens")
    func contentAroundReasoningBlock() async {
        let input = "Before<think>reason</think>After"
        let stream = makeTokenStream(input.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil)
        var order: [ModelRuntimeEvent] = []
        for await event in events {
            if case .usage = event { continue }
            order.append(event)
        }
        #expect(coalesce(order) == [.tokens("Before"), .reasoning("reason"), .tokens("After")])
    }

    @Test("multiple reasoning blocks preserve order in stream")
    func multipleReasoningBlocksPreserveOrder() async {
        let input = "<think>first</think>mid<think>second</think>"
        let stream = makeTokenStream(input.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil)
        var order: [ModelRuntimeEvent] = []
        for await event in events {
            if case .usage = event { continue }
            order.append(event)
        }
        #expect(coalesce(order) == [.reasoning("first"), .tokens("mid"), .reasoning("second")])
    }

    @Test("malformed reasoning block does not lose surrounding answer text")
    func malformedReasoningBlockPreservesText() async {
        let input = "A<think>B"
        let stream = makeTokenStream(input.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil)
        var tokens = ""
        var reasoning = ""
        for await event in events {
            switch event {
            case let .tokens(t): tokens += t
            case let .reasoning(r): reasoning += r
            case .toolInvocation: break
            case .usage: break
            case .tokenLogprobs: break
            }
        }
        #expect(tokens == "A")
        #expect(reasoning == "B")
    }

    @Test("reasoning tags inside tool-call JSON do not emit reasoning events")
    func reasoningTagsInsideToolCallJSON() async {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "get_weather", parameters: .object([:])))
        let json = #"<tool_call>{"name":"get_weather","arguments":{"q":"<think>hi</think>"}}</tool_call>"#
        let stream = makeTokenStream(json.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: [tool]
        )
        var reasoningEmitted = false
        var toolInvoked = false
        for await event in events {
            switch event {
            case .reasoning: reasoningEmitted = true
            case .toolInvocation: toolInvoked = true
            case .tokens: break
            case .usage: break
            case .tokenLogprobs: break
            }
        }
        #expect(toolInvoked)
        #expect(!reasoningEmitted)
    }

    @Test("reasoning tags inside masked XML tool_call block do not emit reasoning events")
    func reasoningTagsInsideMaskedXMLToolBlock() async {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "search", parameters: .object([:])))
        let xml = #"<tool_call>{"name":"search","arguments":{"q":"<think>test</think>"}}</tool_call>"#
        let stream = makeTokenStream(xml.unicodeScalars.map { .token(Int($0.value)) })
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: ["</tool_call>"],
            tools: [tool]
        )
        var reasoningEmitted = false
        var toolInvoked = false
        for await event in events {
            switch event {
            case .reasoning: reasoningEmitted = true
            case .toolInvocation: toolInvoked = true
            case .tokens: break
            case .usage: break
            case .tokenLogprobs: break
            }
        }
        #expect(toolInvoked)
        #expect(!reasoningEmitted)
    }

    @Test("loop detection terminates generation on exact token repetition")
    func loopDetectionTerminatesOnRepetition() async {
        let windowSize = 32
        var tokens: [TokenGeneration] = []
        let pattern = (1 ... windowSize).map(\.self)
        tokens += pattern.map(TokenGeneration.token)
        tokens += pattern.map(TokenGeneration.token)
        tokens += pattern.map(TokenGeneration.token)

        let stream = makeTokenStream(tokens)
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: nil,
            clearCache: {}
        )
        var generatedCount = 0
        for await event in events {
            if case let .usage(_, completion, _, _) = event {
                generatedCount = completion
            }
        }
        #expect(generatedCount <= 2 * windowSize)
    }

    @Test("loop detection sets loopDetected flag in usage event")
    func loopDetectionSetsLoopDetectedFlag() async {
        let windowSize = 32
        var tokens: [TokenGeneration] = []
        let pattern = (1 ... windowSize).map(\.self)
        tokens += pattern.map(TokenGeneration.token)
        tokens += pattern.map(TokenGeneration.token)
        tokens += pattern.map(TokenGeneration.token)

        let stream = makeTokenStream(tokens)
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: nil,
            clearCache: {}
        )
        var loopDetectedFlag: Bool?
        for await event in events {
            if case let .usage(_, _, _, loopDetected) = event {
                loopDetectedFlag = loopDetected
            }
        }
        #expect(loopDetectedFlag == true)
    }

    @Test("normal completion does not set loopDetected flag in usage event")
    func normalCompletionDoesNotSetLoopDetectedFlag() async {
        let tokens = (1 ... 10).map(TokenGeneration.token)
        let stream = makeTokenStream(tokens)
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: nil,
            clearCache: {}
        )
        var loopDetectedFlag: Bool?
        for await event in events {
            if case let .usage(_, _, _, loopDetected) = event {
                loopDetectedFlag = loopDetected
            }
        }
        #expect(loopDetectedFlag == false)
    }

    @Test("logprobs are emitted once per token when side channel is provided")
    func logprobsEmittedFromSideChannel() async {
        let channel = LogprobSideChannel()
        channel.append(TokenLogprobData(token: "H", logprob: -0.5, topLogprobs: []))
        channel.append(TokenLogprobData(token: "I", logprob: -1.0, topLogprobs: []))
        let stream = makeTokenStream([.token(72), .token(73)])
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: nil,
            logprobChannel: channel
        )
        var logprobData: [TokenLogprobData] = []
        for await event in events {
            if case let .tokenLogprobs(data) = event { logprobData.append(data) }
        }
        #expect(logprobData.count == 2)
        #expect(logprobData[0].token == "H")
        #expect(logprobData[0].logprob == -0.5)
        #expect(logprobData[1].token == "I")
        #expect(logprobData[1].logprob == -1.0)
    }

    @Test("logprobs are not emitted when no side channel is provided")
    func logprobsNotEmittedWithoutSideChannel() async {
        let stream = makeTokenStream([.token(72), .token(73)])
        let events = makeAccumulator(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: nil
        )
        var logprobEvents: [TokenLogprobData] = []
        for await event in events {
            if case let .tokenLogprobs(data) = event { logprobEvents.append(data) }
        }
        #expect(logprobEvents.isEmpty)
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func increment() {
        lock.lock()
        storage += 1
        lock.unlock()
    }
}
