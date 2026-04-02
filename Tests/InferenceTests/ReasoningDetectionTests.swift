import Testing
@testable import Inference

@Suite("ReasoningDetection Tests")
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

    @Test("reasoning content split across many fragments")
    func reasoningContentSplitAcrossFragments() {
        let result = segments(["<think>", "part1", " part2", "</think>"])
        #expect(result == [.reasoning("part1 part2")])
    }

    @Test("tag-like text that resolves to unknown tag is flushed as content")
    func tagLikeTextUnknownTag() {
        let result = segments(["<sum", "mary>stuff</summary>"])
        #expect(result == [.content("<summary>stuff</summary>")])
    }
}
