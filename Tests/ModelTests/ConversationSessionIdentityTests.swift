import LLMServerModels
import Testing

@Suite("Conversation session identity")
struct ConversationSessionIdentityTests {
    @Test("body session_id wins over the inbound header")
    func bodyWins() {
        #expect(
            ConversationSessionKey.effective(sessionID: "body-key", forwardedSessionID: "header-key")
                == "body-key"
        )
    }

    @Test("the inbound conversation header is the fallback key")
    func headerFallsBack() {
        #expect(
            ConversationSessionKey.effective(sessionID: nil, forwardedSessionID: "ses_abc")
                == "ses_abc"
        )
        #expect(
            ConversationSessionKey.effective(sessionID: "", forwardedSessionID: "ses_abc")
                == "ses_abc"
        )
    }

    @Test("no identity stays stateless")
    func noIdentity() {
        #expect(ConversationSessionKey.effective(sessionID: nil, forwardedSessionID: nil) == nil)
        #expect(ConversationSessionKey.effective(sessionID: "", forwardedSessionID: "") == nil)
    }
}
