@testable import Inference
import Testing

struct ReasoningDetectionTests {
    private func segments(_ fragments: [String]) -> [ReasoningSegment] {
        var parser = ReasoningDetection()
        var result: [ReasoningSegment] = []
        for fragment in fragments {
            result += parser.feed(fragment)
        }
        result += parser.flush()
        return result
    }

    private func segments(_ input: String) -> [ReasoningSegment] {
        segments([input])
    }

    @Test("think tag in one fragment emits reasoning")
    func thinkTagOneFragment() {
        let result = segments("<think>Hello</think>")
        #expect(result == [.reasoning("Hello")])
    }

    @Test("thinking tag in one fragment emits reasoning")
    func thinkingTagOneFragment() {
        let result = segments("<thinking>Hello</thinking>")
        #expect(result == [.reasoning("Hello")])
    }

    @Test("answer text before reasoning block is emitted as content")
    func contentBeforeReasoning() {
        let result = segments("Intro<think>reason</think>")
        #expect(result == [.content("Intro"), .reasoning("reason")])
    }

    @Test("answer text after reasoning block is emitted as content")
    func contentAfterReasoning() {
        let result = segments("<think>reason</think>Answer")
        #expect(result == [.reasoning("reason"), .content("Answer")])
    }

    @Test("content before and after reasoning block")
    func contentAroundReasoning() {
        let result = segments("Before<think>reason</think>After")
        #expect(result == [.content("Before"), .reasoning("reason"), .content("After")])
    }

    @Test("opening think tag split across two fragments")
    func openTagSplitAcrossFragments() {
        let result = segments(["<thi", "nk>Hello</think>"])
        #expect(result == [.reasoning("Hello")])
    }

    @Test("closing think tag split across two fragments")
    func closeTagSplitAcrossFragments() {
        let result = segments(["<think>Hello</thi", "nk>"])
        #expect(result == [.reasoning("Hello")])
    }

    @Test("entire tag split character by character")
    func openTagCharByChar() {
        let result = segments(["<", "t", "h", "i", "n", "k", ">", "X", "<", "/", "t", "h", "i", "n", "k", ">"])
        #expect(result == [.reasoning("X")])
    }

    @Test("multiple reasoning blocks preserve order")
    func multipleReasoningBlocks() {
        let result = segments("<think>first</think>mid<think>second</think>")
        #expect(result == [.reasoning("first"), .content("mid"), .reasoning("second")])
    }

    @Test("unknown tag is treated as ordinary content")
    func unknownTagIsContent() {
        let result = segments("<summary>foo</summary>")
        #expect(result == [.content("<summary>foo</summary>")])
    }

    @Test("incomplete open tag at EOF is flushed as content")
    func incompleteOpenTagAtEOF() {
        let result = segments("<thi")
        #expect(result == [.content("<thi")])
    }

    @Test("incomplete close tag at EOF flushes reasoning content seen so far")
    func incompleteCloseTagAtEOF() {
        let result = segments("<think>hello</thi")
        #expect(result == [.reasoning("hello"), .content("</thi")])
    }

    @Test("malformed tag sequence with mismatched close is flushed as content")
    func malformedTagMismatchedClose() {
        let result = segments("<think>text</thinking>")
        #expect(result == [.reasoning("text"), .content("</thinking>")])
    }

    @Test("bare less-than without valid tag is emitted as content")
    func bareLessThan() {
        let result = segments("a < b")
        #expect(result == [.content("a < b")])
    }

    @Test("empty reasoning block emits empty reasoning")
    func emptyReasoningBlock() {
        let result = segments("<think></think>")
        #expect(result == [.reasoning("")])
    }

    @Test("plain text with no tags emits as content")
    func plainText() {
        let result = segments("Hello world")
        #expect(result == [.content("Hello world")])
    }

    @Test("reasoning tokens stream before close tag arrives")
    func reasoningStreamsBeforeCloseTag() {
        var parser = ReasoningDetection()
        var seen: [ReasoningSegment] = []
        seen += parser.feed("<think>")
        seen += parser.feed("Hello World!")
        let hasReasoning = seen.contains { if case .reasoning = $0 { true } else { false } }
        #expect(hasReasoning)
    }

    @Test("reasoning content split across many fragments")
    func reasoningContentSplitAcrossFragments() {
        let result = segments(["<think>", "part1", " part2", "</think>"])
        let text = result.compactMap { if case let .reasoning(r) = $0 { r } else { nil } }.joined()
        #expect(text == "part1 part2")
    }

    @Test("tag-like text that resolves to unknown tag is flushed as content")
    func tagLikeTextUnknownTag() {
        let result = segments(["<sum", "mary>stuff</summary>"])
        #expect(result == [.content("<summary>stuff</summary>")])
    }

    @Test("long plain-text stream produces no false reasoning events")
    func longPlainTextNoFalseReasoning() {
        let longText = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 200)
        let result = segments(longText)
        let hasReasoning = result.contains { if case .reasoning = $0 { return true }
            return false
        }
        #expect(!hasReasoning)
        let joined = result.compactMap { if case let .content(t) = $0 { t } else { nil } }.joined()
        #expect(joined == longText)
    }

    @Test("long reasoning section accumulates correctly")
    func longReasoningSection() {
        let inner = String(repeating: "step reasoning unit ", count: 200)
        let input = "<think>\(inner)</think>"
        let result = segments(input)
        #expect(result == [.reasoning(inner)])
    }

    @Test("many alternating reasoning and content blocks preserve order")
    func manyAlternatingBlocks() {
        var input = ""
        var expected: [ReasoningSegment] = []
        for i in 0 ..< 5 {
            let r = "reason\(i)"
            let c = "content\(i)"
            input += "<think>\(r)</think>\(c)"
            expected.append(.reasoning(r))
            expected.append(.content(c))
        }
        let result = segments(input)
        #expect(result == expected)
    }

    @Test("reasoning-like text split char by char across many fragments produces correct output")
    func reasoningLikeTextSplitCharByChar() {
        let input = "<think>abc</think>xyz"
        let fragments = input.map { String($0) }
        let result = segments(fragments)
        let reasoning = result.compactMap { if case let .reasoning(r) = $0 { r } else { nil } }.joined()
        let content = result.compactMap { if case let .content(c) = $0 { c } else { nil } }.joined()
        #expect(reasoning == "abc")
        #expect(content == "xyz")
    }

    @Test("nested less-than inside reasoning content is preserved")
    func lessThanInsideReasoning() {
        let result = segments("<think>a < b</think>")
        #expect(result == [.reasoning("a < b")])
    }

    @Test("open tag with space is not treated as reasoning tag")
    func openTagWithSpaceIsContent() {
        let result = segments("<think >hello</think >")
        #expect(result == [.content("<think >hello</think >")])
    }

    @Test("close tag for wrong allowlisted tag is emitted as content after reasoning")
    func closeTagWrongAllowlisted() {
        let result = segments("<think>text</thinking>")
        #expect(result == [.reasoning("text"), .content("</thinking>")])
    }

    @Test("partial close tag mid-stream resolves correctly when completed")
    func partialCloseTagMidStream() {
        let result = segments(["<think>hello</thi", "nk> world"])
        #expect(result == [.reasoning("hello"), .content(" world")])
    }

    // MARK: - Closing tag must NOT open a reasoning block

    @Test("standalone </think> in text state is treated as content, not reasoning trigger")
    func closingThinkTagInTextIsContent() {
        let result = segments("</think>Answer")
        #expect(result == [.content("</think>Answer")])
    }

    @Test("</thinking> in text state is treated as content")
    func closingThinkingTagInTextIsContent() {
        let result = segments("</thinking>Answer")
        #expect(result == [.content("</thinking>Answer")])
    }

    @Test("</think> split across fragments in text state is treated as content")
    func closingThinkTagSplitInTextIsContent() {
        let result = segments(["</thi", "nk>Answer"])
        #expect(result == [.content("</think>Answer")])
    }

    // MARK: - Pre-injected reasoning tag (template pre-injects <think>)

    @Test("preInjectedTag: stream starts in reasoning mode, answer after </think> is content")
    func preInjectedTagBasic() {
        var parser = ReasoningDetection(preInjectedTag: "think")
        var result: [ReasoningSegment] = []
        result += parser.feed("This is thinking")
        result += parser.feed("</think>")
        result += parser.feed("This is the answer")
        result += parser.flush()
        let reasoning = result.compactMap { if case let .reasoning(r) = $0 { r } else { nil } }.joined()
        let content = result.compactMap { if case let .content(c) = $0 { c } else { nil } }.joined()
        #expect(reasoning == "This is thinking")
        #expect(content == "This is the answer")
    }

    @Test("preInjectedTag: close tag split across fragments works correctly")
    func preInjectedTagCloseTagSplit() {
        var parser = ReasoningDetection(preInjectedTag: "think")
        var result: [ReasoningSegment] = []
        result += parser.feed("reasoning</th")
        result += parser.feed("ink>answer")
        result += parser.flush()
        let reasoning = result.compactMap { if case let .reasoning(r) = $0 { r } else { nil } }.joined()
        let content = result.compactMap { if case let .content(c) = $0 { c } else { nil } }.joined()
        #expect(reasoning == "reasoning")
        #expect(content == "answer")
    }

    @Test("preInjectedTag: flush with no close tag emits all as reasoning")
    func preInjectedTagFlushWithoutClose() {
        var parser = ReasoningDetection(preInjectedTag: "think")
        var result: [ReasoningSegment] = []
        result += parser.feed("still thinking...")
        result += parser.flush()
        let reasoning = result.compactMap { if case let .reasoning(r) = $0 { r } else { nil } }.joined()
        #expect(reasoning == "still thinking...")
    }
}
