import Foundation
@testable import Inference
import Testing

struct SessionPrefixPlannerTests {
    private let system = SessionMessageSignature(role: "system", content: "be terse")
    private let firstUser = SessionMessageSignature(role: "user", content: "hello")
    private let assistant = SessionMessageSignature(role: "assistant", content: "hi")
    private let secondUser = SessionMessageSignature(role: "user", content: "again")

    @Test("an appended user turn reuses the recorded history")
    func appendedTurnReusesHistory() {
        let previous = [system, firstUser, assistant]
        let incoming = previous + [secondUser]
        #expect(SessionPrefixPlanner.suffixStart(previous: previous, incoming: incoming) == 3)
    }

    @Test("a rewritten assistant turn rebuilds")
    func rewrittenTurnRebuilds() {
        let previous = [system, firstUser, assistant]
        let editedAssistant = SessionMessageSignature(role: "assistant", content: "different")
        let incoming = [system, firstUser, editedAssistant, secondUser]
        #expect(SessionPrefixPlanner.suffixStart(previous: previous, incoming: incoming) == nil)
    }

    @Test("an identical transcript has no new messages to feed")
    func identicalTranscriptHasNoSuffix() {
        let previous = [system, firstUser, assistant]
        #expect(SessionPrefixPlanner.suffixStart(previous: previous, incoming: previous) == nil)
    }

    @Test("an empty or longer incoming transcript does not reuse")
    func emptyOrShorterTranscriptDoesNotReuse() {
        let previous = [system, firstUser]
        #expect(SessionPrefixPlanner.suffixStart(previous: [], incoming: previous) == nil)
        #expect(SessionPrefixPlanner.suffixStart(previous: previous, incoming: [system]) == nil)
    }

    @Test("media and tool identity participate in the comparison")
    func mediaAndToolIdentityParticipate() {
        let previous = [
            SessionMessageSignature(role: "user", content: "look", imageCount: 1)
        ]
        let withoutImage = [
            SessionMessageSignature(role: "user", content: "look")
        ]
        let incoming = withoutImage + [secondUser]
        #expect(SessionPrefixPlanner.suffixStart(previous: previous, incoming: incoming) == nil)
    }

    @Test("an identical tool-call turn extends the recorded history")
    func identicalToolCallTurnExtendsHistory() {
        let toolAssistant = SessionMessageSignature(
            role: "assistant",
            content: "",
            toolCalls: [
                .init(name: "read_dms", argumentsJSON: #"{"key": "alpha"}"#)
            ]
        )
        let toolResult = SessionMessageSignature(
            role: "tool",
            content: #"{"status": "ok"}"#,
            hasTool: true,
            toolResultName: "read_dms"
        )
        let previous = [system, firstUser, toolAssistant, toolResult]
        let incoming = previous + [secondUser]
        #expect(SessionPrefixPlanner.suffixStart(previous: previous, incoming: incoming) == 4)
    }

    @Test("rewritten tool-call arguments rebuild")
    func rewrittenToolCallArgumentsRebuild() {
        let toolAssistant = SessionMessageSignature(
            role: "assistant",
            content: "",
            toolCalls: [
                .init(name: "read_dms", argumentsJSON: #"{"key": "alpha"}"#)
            ]
        )
        let editedToolAssistant = SessionMessageSignature(
            role: "assistant",
            content: "",
            toolCalls: [
                .init(name: "read_dms", argumentsJSON: #"{"key": "beta"}"#)
            ]
        )
        let previous = [system, firstUser, toolAssistant]
        let incoming = [system, firstUser, editedToolAssistant, secondUser]
        #expect(SessionPrefixPlanner.suffixStart(previous: previous, incoming: incoming) == nil)
    }

    @Test("a rewritten tool result payload rebuilds")
    func rewrittenToolResultPayloadRebuilds() {
        let toolAssistant = SessionMessageSignature(
            role: "assistant",
            content: "",
            toolCalls: [.init(name: "read_dms", argumentsJSON: "{}")]
        )
        let resultOne = SessionMessageSignature(
            role: "tool",
            content: #"{"status": "ok"}"#,
            hasTool: true,
            toolResultName: "read_dms"
        )
        let resultTwo = SessionMessageSignature(
            role: "tool",
            content: #"{"status": "error"}"#,
            hasTool: true,
            toolResultName: "read_dms"
        )
        let previous = [system, firstUser, toolAssistant, resultOne]
        let incoming = [system, firstUser, toolAssistant, resultTwo, secondUser]
        #expect(SessionPrefixPlanner.suffixStart(previous: previous, incoming: incoming) == nil)
    }

    @Test("tool-call arguments JSON is canonicalized regardless of key order or whitespace")
    func toolCallArgumentsCanonicalized() {
        let compact = SessionMessageSignature.ToolCallIdentity(
            name: "read_dms",
            argumentsJSON: #"{"b":2,"a":1}"#
        )
        let spaced = SessionMessageSignature.ToolCallIdentity(
            name: "read_dms",
            argumentsJSON: #"{"a": 1, "b": 2}"#
        )
        #expect(compact == spaced)
    }

    @Test("appending a tool result after assistant tool calls extends history")
    func appendingToolResultExtendsHistory() {
        let toolAssistant = SessionMessageSignature(
            role: "assistant",
            content: "",
            hasTool: true,
            toolCalls: [.init(name: "read_dms", argumentsJSON: #"{"key":"alpha"}"#)]
        )
        let toolResult = SessionMessageSignature(
            role: "tool",
            content: #"{"status":"ok"}"#,
            hasTool: true,
            toolResultName: "read_dms"
        )
        let previous = [system, firstUser, toolAssistant]
        let incoming = previous + [toolResult]
        #expect(SessionPrefixPlanner.suffixStart(previous: previous, incoming: incoming) == 3)
    }

    @Test("assistant turn preserving text alongside tool calls reuses when echoed back")
    func assistantTextWithToolCallsPreserved() {
        let recorded = SessionMessageSignature(
            role: "assistant",
            content: "Checking status.",
            hasTool: true,
            toolCalls: [.init(name: "read_dms", argumentsJSON: #"{"key":"alpha"}"#)]
        )
        let droppedText = SessionMessageSignature(
            role: "assistant",
            content: "",
            hasTool: true,
            toolCalls: [.init(name: "read_dms", argumentsJSON: #"{"key":"alpha"}"#)]
        )
        let toolResult = SessionMessageSignature(
            role: "tool",
            content: #"{"status":"ok"}"#,
            hasTool: true,
            toolResultName: "read_dms"
        )
        let previous = [system, firstUser, recorded]
        #expect(SessionPrefixPlanner.suffixStart(previous: previous, incoming: previous + [toolResult]) == 3)
        #expect(
            SessionPrefixPlanner.suffixStart(
                previous: [system, firstUser, droppedText],
                incoming: [system, firstUser, recorded, toolResult]
            ) == nil
        )
    }
}
