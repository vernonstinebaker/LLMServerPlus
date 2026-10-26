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
}
