import Foundation
import MLXLMCommon
import Testing
import Tokenizers
import Inference
import LLMServerModels

private final class StubTokenizer: Tokenizer, @unchecked Sendable {
    private let decodeMap: [String: String]

    init(decodeMap: [String: String] = [:]) {
        self.decodeMap = decodeMap
    }

    func tokenize(text: String) -> [String] { text.map(String.init) }
    func encode(text: String) -> [Int] { text.unicodeScalars.map { Int($0.value) } }
    func encode(text: String, addSpecialTokens: Bool) -> [Int] { encode(text: text) }
    func callAsFunction(_ text: String, addSpecialTokens: Bool) -> [Int] { encode(text: text) }
    func decode(tokens: [Int]) -> String {
        let key = tokens.map(String.init).joined(separator: ",")
        if let mapped = decodeMap[key] { return mapped }
        return tokens.map { id in
            guard id >= 32, id <= 126, let scalar = Unicode.Scalar(id) else { return " " }
            return String(scalar)
        }.joined()
    }
    func decode(tokens: [Int], skipSpecialTokens: Bool) -> String { decode(tokens: tokens) }
    func convertTokenToId(_ token: String) -> Int? { token.unicodeScalars.first.map { Int($0.value) } }
    func convertTokensToIds(_ tokens: [String]) -> [Int?] { tokens.map(convertTokenToId) }
    func convertIdToToken(_ id: Int) -> String? {
        guard id >= 32, id <= 126, let scalar = Unicode.Scalar(id) else { return nil }
        return String(scalar)
    }
    func convertIdsToTokens(_ ids: [Int]) -> [String?] { ids.map(convertIdToToken) }
    var bosToken: String? { nil }
    var bosTokenId: Int? { nil }
    var eosToken: String? { nil }
    var eosTokenId: Int? { nil }
    var unknownToken: String? { nil }
    var unknownTokenId: Int? { nil }
    var hasChatTemplate: Bool { false }
    func applyChatTemplate(messages: [Tokenizers.Message]) throws -> [Int] { [] }
    func applyChatTemplate(messages: [Tokenizers.Message], tools: [Tokenizers.ToolSpec]?) throws -> [Int] { [] }
    func applyChatTemplate(messages: [Tokenizers.Message], tools: [Tokenizers.ToolSpec]?, additionalContext: [String: any Sendable]?) throws -> [Int] { [] }
    func applyChatTemplate(messages: [Tokenizers.Message], chatTemplate: Tokenizers.ChatTemplateArgument) throws -> [Int] { [] }
    func applyChatTemplate(messages: [Tokenizers.Message], chatTemplate: String) throws -> [Int] { [] }
    func applyChatTemplate(messages: [Tokenizers.Message], chatTemplate: Tokenizers.ChatTemplateArgument?, addGenerationPrompt: Bool, truncation: Bool, maxLength: Int?, tools: [Tokenizers.ToolSpec]?) throws -> [Int] { [] }
    func applyChatTemplate(messages: [Tokenizers.Message], chatTemplate: Tokenizers.ChatTemplateArgument?, addGenerationPrompt: Bool, truncation: Bool, maxLength: Int?, tools: [Tokenizers.ToolSpec]?, additionalContext: [String: any Sendable]?) throws -> [Int] { [] }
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

@Suite("StreamAccumulator Tests")
struct StreamAccumulatorTests {
    private var tokenizer: StubTokenizer { StubTokenizer() }

    private func makeTokenStream(_ events: [TokenGeneration]) -> AsyncStream<TokenGeneration> {
        AsyncStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish()
        }
    }

    private func drainTokens<S: AsyncSequence>(_ stream: S) async throws -> String where S.Element == ModelRuntimeEvent {
        var text = ""
        for try await event in stream {
            if case .tokens(let chunk) = event { text += chunk }
        }
        return text
    }

    @Test("emits decoded text for tokens")
    func emitsDecodedText() async throws {
        let stream = makeTokenStream([.token(72), .token(73)])
        let text = try await drainTokens(StreamAccumulator.accumulate(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil))
        #expect(text == "HI")
    }

    @Test("stop sequence truncates output")
    func stopSequenceTruncates() async throws {
        let stream = makeTokenStream([65, 66, 67, 68].map(TokenGeneration.token))
        let text = try await drainTokens(StreamAccumulator.accumulate(events: stream, tokenizer: tokenizer, stopSequences: ["BC"], tools: nil))
        #expect(text == "A")
    }

    @Test("tool detection emits tool invocation")
    func detectsToolInvocation() async {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "get_weather", parameters: .object([:])))
        let json = #"{"function":{"name":"get_weather","arguments":{"city":"SF"}}}"#
        let events = StreamAccumulator.accumulate(
            events: makeTokenStream(json.unicodeScalars.map { .token(Int($0.value)) }),
            tokenizer: tokenizer,
            stopSequences: [],
            tools: [tool]
        )
        var invocation: (String, String)?
        for await event in events {
            if case .toolInvocation(let name, let args) = event { invocation = (name, args) }
        }
        #expect(invocation?.0 == "get_weather")
        #expect(invocation?.1.contains("SF") == true)
    }

    @Test("prefill progress clears after first token")
    func prefillProgressClears() async throws {
        let tracker = InferenceProgressManager()
        await MainActor.run { tracker.prefillWillStart(tokenCount: 5) }
        _ = try await drainTokens(StreamAccumulator.accumulate(events: makeTokenStream([.token(65)]), tokenizer: tokenizer, stopSequences: [], tools: nil, progressTracker: tracker))
        try await Task.sleep(for: .milliseconds(50))
        let value = await MainActor.run { tracker.prefillTokenCount }
        #expect(value == nil)
    }

    @Test("buffers overlapping partial stop sequence until resolved")
    func buffersPartialStopSequence() async throws {
        let stream = makeTokenStream([83, 84, 79, 80, 33].map(TokenGeneration.token))
        let text = try await drainTokens(StreamAccumulator.accumulate(events: stream, tokenizer: tokenizer, stopSequences: ["STOP"], tools: nil))
        #expect(text.isEmpty)
    }

    @Test("does not emit replacement character while utf8 sequence is incomplete")
    func buffersReplacementCharacterTail() async throws {
        let tokenizer = StubTokenizer(decodeMap: [
            "1": "A\u{FFFD}",
            "1,2": "Aé",
        ])
        let stream = makeTokenStream([.token(1), .token(2)])
        let text = try await drainTokens(StreamAccumulator.accumulate(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil))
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
            "1,2,3,4,5,6,7,8,9": "ABCDEFGHI",
        ])
        let stream = makeTokenStream((1...9).map(TokenGeneration.token))
        let text = try await drainTokens(StreamAccumulator.accumulate(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil))
        #expect(text == "ABCDEFGHI")
    }

    @Test("clears MLX cache periodically during long generation")
    func clearsCachePeriodicallyDuringGeneration() async throws {
        let stream = makeTokenStream((1...65).map(TokenGeneration.token))
        let clearCounter = LockedCounter()

        _ = try await drainTokens(StreamAccumulator.accumulate(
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
        _ = try await drainTokens(StreamAccumulator.accumulate(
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
        let events = StreamAccumulator.accumulate(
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
        let events = StreamAccumulator.accumulate(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: [tool]
        )
        var invocation: (String, String)?
        for await event in events {
            if case .toolInvocation(let name, let args) = event { invocation = (name, args) }
        }
        #expect(invocation?.0 == "web_search")
        #expect(invocation?.1.contains("query") == true)
    }

    @Test("GLM XML tool call without braces does not leak tokens")
    func glmXMLToolCallDoesNotLeakTokens() async {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "web_search", parameters: .object([:])))
        let xml = "<tool_call>web_search<arg_key>query</arg_key><arg_value>swift concurrency</arg_value></tool_call>"
        let stream = makeTokenStream(xml.unicodeScalars.map { .token(Int($0.value)) })
        let events = StreamAccumulator.accumulate(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: [tool]
        )
        var tokenText = ""
        for await event in events {
            if case .tokens(let chunk) = event { tokenText += chunk }
        }
        #expect(tokenText.isEmpty)
    }

    @Test("masking tool_call block emits toolInvocation on finish")
    func maskingToolCallBlockEmitsInvocation() async {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "search", parameters: .object([:])))
        let xml = #"<tool_call>{"function":{"name":"search","arguments":{"q":"hello"}}}</tool_call>"#
        let stream = makeTokenStream(xml.unicodeScalars.map { .token(Int($0.value)) })
        let events = StreamAccumulator.accumulate(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: ["</tool_call>"],
            tools: [tool]
        )
        var invocations: [(String, String)] = []
        for await event in events {
            if case .toolInvocation(let name, let args) = event { invocations.append((name, args)) }
        }
        #expect(invocations.count >= 1)
        #expect(invocations.first?.0 == "search")
    }

    @Test("think tag emits reasoning event not tokens")
    func thinkTagEmitsReasoning() async throws {
        let input = "<think>some reasoning</think>"
        let stream = makeTokenStream(input.unicodeScalars.map { .token(Int($0.value)) })
        let events = StreamAccumulator.accumulate(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil)
        var reasoning = ""
        var tokens = ""
        for await event in events {
            switch event {
            case .tokens(let t): tokens += t
            case .reasoning(let r): reasoning += r
            case .toolInvocation: break
            case .usage: break
            }
        }
        #expect(reasoning == "some reasoning")
        #expect(tokens.isEmpty)
    }

    @Test("thinking tag emits reasoning event not tokens")
    func thinkingTagEmitsReasoning() async throws {
        let input = "<thinking>deep thought</thinking>"
        let stream = makeTokenStream(input.unicodeScalars.map { .token(Int($0.value)) })
        let events = StreamAccumulator.accumulate(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil)
        var reasoning = ""
        for await event in events {
            if case .reasoning(let r) = event { reasoning += r }
        }
        #expect(reasoning == "deep thought")
    }

    @Test("content before and after reasoning block stays as tokens")
    func contentAroundReasoningBlock() async throws {
        let input = "Before<think>reason</think>After"
        let stream = makeTokenStream(input.unicodeScalars.map { .token(Int($0.value)) })
        let events = StreamAccumulator.accumulate(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil)
        var order: [ModelRuntimeEvent] = []
        for await event in events {
            if case .usage = event { continue }
            order.append(event)
        }
        #expect(order == [.tokens("Before"), .reasoning("reason"), .tokens("After")])
    }

    @Test("multiple reasoning blocks preserve order in stream")
    func multipleReasoningBlocksPreserveOrder() async throws {
        let input = "<think>first</think>mid<think>second</think>"
        let stream = makeTokenStream(input.unicodeScalars.map { .token(Int($0.value)) })
        let events = StreamAccumulator.accumulate(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil)
        var order: [ModelRuntimeEvent] = []
        for await event in events {
            if case .usage = event { continue }
            order.append(event)
        }
        #expect(order == [.reasoning("first"), .tokens("mid"), .reasoning("second")])
    }

    @Test("malformed reasoning block does not lose surrounding answer text")
    func malformedReasoningBlockPreservesText() async throws {
        let input = "A<think>B"
        let stream = makeTokenStream(input.unicodeScalars.map { .token(Int($0.value)) })
        let events = StreamAccumulator.accumulate(events: stream, tokenizer: tokenizer, stopSequences: [], tools: nil)
        var tokens = ""
        var reasoning = ""
        for await event in events {
            switch event {
            case .tokens(let t): tokens += t
            case .reasoning(let r): reasoning += r
            case .toolInvocation: break
            case .usage: break
            }
        }
        #expect(tokens == "A")
        #expect(reasoning == "B")
    }

    @Test("reasoning tags inside tool-call JSON do not emit reasoning events")
    func reasoningTagsInsideToolCallJSON() async {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "get_weather", parameters: .object([:])))
        let json = #"{"function":{"name":"get_weather","arguments":{"q":"<think>hi</think>"}}}"#
        let stream = makeTokenStream(json.unicodeScalars.map { .token(Int($0.value)) })
        let events = StreamAccumulator.accumulate(events: stream, tokenizer: tokenizer, stopSequences: [], tools: [tool])
        var reasoningEmitted = false
        var toolInvoked = false
        for await event in events {
            switch event {
            case .reasoning: reasoningEmitted = true
            case .toolInvocation: toolInvoked = true
            case .tokens: break
            case .usage: break
            }
        }
        #expect(toolInvoked)
        #expect(!reasoningEmitted)
    }

    @Test("usage event is emitted with correct token counts")
    func usageEventEmittedWithCorrectCounts() async throws {
        let input = "Hello"
        let stream = makeTokenStream(input.unicodeScalars.map { .token(Int($0.value)) })
        let events = StreamAccumulator.accumulate(
            events: stream,
            tokenizer: tokenizer,
            stopSequences: [],
            tools: nil,
            promptTokenCount: 7
        )
        var usagePrompt: Int?
        var usageCompletion: Int?
        for await event in events {
            if case .usage(let p, let c) = event {
                usagePrompt = p
                usageCompletion = c
            }
        }
        #expect(usagePrompt == 7)
        #expect(usageCompletion == input.unicodeScalars.count)
    }

    @Test("reasoning tags inside masked XML tool_call block do not emit reasoning events")
    func reasoningTagsInsideMaskedXMLToolBlock() async {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "search", parameters: .object([:])))
        let xml = #"<tool_call>{"function":{"name":"search","arguments":{"q":"<think>test</think>"}}}</tool_call>"#
        let stream = makeTokenStream(xml.unicodeScalars.map { .token(Int($0.value)) })
        let events = StreamAccumulator.accumulate(events: stream, tokenizer: tokenizer, stopSequences: ["</tool_call>"], tools: [tool])
        var reasoningEmitted = false
        var toolInvoked = false
        for await event in events {
            switch event {
            case .reasoning: reasoningEmitted = true
            case .toolInvocation: toolInvoked = true
            case .tokens: break
            case .usage: break
            }
        }
        #expect(toolInvoked)
        #expect(!reasoningEmitted)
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
