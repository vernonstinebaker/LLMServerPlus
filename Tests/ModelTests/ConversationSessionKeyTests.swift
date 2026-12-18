import Foundation
import LLMServerModels
import Testing

struct ConversationSessionKeyTests {
    private func request(
        model: String = "glm-5.3-flash",
        system: [String] = [],
        messages: [OpenAIModels.ChatMessage],
        forwarded: String? = nil,
        bodySessionID: String? = nil
    ) -> OpenAIModels.ChatCompletionRequest {
        let systemMessages = system.map { OpenAIModels.ChatMessage(role: "system", content: .text($0)) }
        return OpenAIModels.ChatCompletionRequest(
            model: model,
            messages: systemMessages + messages,
            sessionId: bodySessionID,
            forwardedSessionID: forwarded
        )
    }

    @Test("Inbound header wins over body session_id and the derived key")
    func inboundWins() {
        let req = request(
            messages: [.init(role: "user", content: .text("hi"))],
            forwarded: "conv-7",
            bodySessionID: "body-9"
        )
        #expect(ConversationSessionKey.resolve(
            inbound: req.forwardedSessionID,
            bodySessionID: req.sessionId,
            request: req
        ) == "conv-7")
    }

    @Test("Body session_id is used when no inbound header exists")
    func bodyFallback() {
        let req = request(
            messages: [.init(role: "user", content: .text("hi"))],
            bodySessionID: "body-9"
        )
        #expect(ConversationSessionKey.resolve(
            inbound: nil,
            bodySessionID: req.sessionId,
            request: req
        ) == "body-9")
    }

    @Test("Derived key is stable across turns of one conversation")
    func stableAcrossTurns() {
        let first = request(messages: [.init(role: "user", content: .text("explain MLX"))])
        let second = request(messages: [
            .init(role: "user", content: .text("explain MLX")),
            .init(role: "assistant", content: .text("MLX is...")),
            .init(role: "user", content: .text("and caching?"))
        ])
        #expect(ConversationSessionKey.derived(for: first) == ConversationSessionKey.derived(for: second))
    }

    @Test("Derived key changes when the conversation prefix changes")
    func changesWithPrefix() {
        let base = request(messages: [.init(role: "user", content: .text("explain MLX"))])
        let otherUser = request(messages: [.init(role: "user", content: .text("explain vLLM"))])
        let otherModel = request(
            model: "deepseek-v4-pro",
            messages: [.init(role: "user", content: .text("explain MLX"))]
        )
        let otherSystem = request(
            system: ["be terse"],
            messages: [.init(role: "user", content: .text("explain MLX"))]
        )
        let derived = ConversationSessionKey.derived(for: base)
        #expect(derived != ConversationSessionKey.derived(for: otherUser))
        #expect(derived != ConversationSessionKey.derived(for: otherModel))
        #expect(derived != ConversationSessionKey.derived(for: otherSystem))
    }

    @Test("Derived key is deterministic and well formed")
    func derivedFormat() {
        let req = request(messages: [])
        let key = ConversationSessionKey.derived(for: req)
        #expect(key == ConversationSessionKey.derived(for: req))
        #expect(key.hasPrefix("llmserverplus-"))
        let suffix = key.dropFirst("llmserverplus-".count)
        #expect(suffix.count == 16)
        #expect(suffix.allSatisfy { $0.isHexDigit })
    }

    @Test("providerSessionID keeps trimmed printable ASCII up to the Command Code limit")
    func providerSessionIDAcceptsUsableValues() {
        #expect(ConversationSessionKey.providerSessionID(" conv-7 ", fallback: "fallback") == "conv-7")
        let longest = String(repeating: "a", count: ConversationSessionKey.commandCodeMaxSessionIDLength)
        #expect(ConversationSessionKey.providerSessionID(longest, fallback: "fallback") == longest)
    }

    @Test("providerSessionID replaces unusable values with the fallback")
    func providerSessionIDRejectsUnusableValues() {
        let limit = ConversationSessionKey.commandCodeMaxSessionIDLength
        let unusable = ["", "   ", "\t\n", "conv-é", "conv\u{7F}", "conv\t7", String(repeating: "a", count: limit + 1)]
        for value in unusable {
            #expect(
                ConversationSessionKey.providerSessionID(value, fallback: "fallback") == "fallback",
                "\(value.debugDescription)"
            )
        }
    }

    @Test("The derived key is always usable as a provider session id")
    func derivedKeyIsProviderSessionID() {
        let key = ConversationSessionKey.derived(for: request(messages: []))
        #expect(ConversationSessionKey.providerSessionID(key, fallback: "fallback") == key)
    }

    @Test("Forwarded session is transport metadata and never hits the wire")
    func transportMetadataOnly() throws {
        let req = request(
            messages: [.init(role: "user", content: .text("hi"))],
            forwarded: "conv-7"
        )
        let encoded = try JSONCoding.encode(req)
        let body = try #require(String(data: encoded, encoding: .utf8))
        #expect(!body.contains("forwardedSessionID"))
        #expect(!body.contains("conv-7"))

        let decoded = try JSONCoding.decode(
            OpenAIModels.ChatCompletionRequest.self,
            from: Data(#"{"model":"m","messages":[],"forwardedSessionID":"conv-7"}"#.utf8)
        )
        #expect(decoded.forwardedSessionID == nil)
    }

    @Test("with(model:) and with(stream:) preserve the forwarded session")
    func copiesPreserveMetadata() {
        let req = request(
            messages: [.init(role: "user", content: .text("hi"))],
            forwarded: "conv-7"
        )
        #expect(req.with(model: "other").forwardedSessionID == "conv-7")
        #expect(req.with(stream: true).forwardedSessionID == "conv-7")
    }
}
