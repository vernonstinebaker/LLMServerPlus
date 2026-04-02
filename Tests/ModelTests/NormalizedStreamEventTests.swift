import Foundation
import Testing
import LLMServerModels

@Suite("NormalizedStreamEvent Tests")
struct NormalizedStreamEventTests {
    @Test("content case is equatable to itself")
    func contentEquatable() {
        #expect(NormalizedStreamEvent.content("hello") == NormalizedStreamEvent.content("hello"))
        #expect(NormalizedStreamEvent.content("hello") != NormalizedStreamEvent.content("world"))
    }

    @Test("reasoning case is equatable to itself")
    func reasoningEquatable() {
        #expect(NormalizedStreamEvent.reasoning("think") == NormalizedStreamEvent.reasoning("think"))
        #expect(NormalizedStreamEvent.reasoning("a") != NormalizedStreamEvent.reasoning("b"))
    }

    @Test("content and reasoning are distinct cases")
    func contentAndReasoningDistinct() {
        #expect(NormalizedStreamEvent.content("x") != NormalizedStreamEvent.reasoning("x"))
    }

    @Test("toolInvocation case is equatable by name and args")
    func toolInvocationEquatable() {
        let a = NormalizedStreamEvent.toolInvocation(name: "fn", argsJSON: "{}")
        let b = NormalizedStreamEvent.toolInvocation(name: "fn", argsJSON: "{}")
        let c = NormalizedStreamEvent.toolInvocation(name: "other", argsJSON: "{}")
        #expect(a == b)
        #expect(a != c)
    }

    @Test("finish with nil reason equals finish with nil reason")
    func finishNilEquatable() {
        #expect(NormalizedStreamEvent.finish(reason: nil) == NormalizedStreamEvent.finish(reason: nil))
    }

    @Test("finish with different reasons are not equal")
    func finishDifferentReasons() {
        #expect(NormalizedStreamEvent.finish(reason: "stop") != NormalizedStreamEvent.finish(reason: "length"))
        #expect(NormalizedStreamEvent.finish(reason: "stop") != NormalizedStreamEvent.finish(reason: nil))
    }
}
