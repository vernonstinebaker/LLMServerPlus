import Foundation
import LLMServerModels

enum ProviderRequestHeaders {
    static func apply(
        to request: inout URLRequest,
        configured: [String: String],
        chatRequest: OpenAIModels.ChatCompletionRequest? = nil
    ) {
        request.setValue(LLMServerIdentity.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        for (header, value) in configured {
            request.setValue(value, forHTTPHeaderField: header)
        }
        guard let chatRequest else { return }
        let sessionID = ConversationSessionKey.resolve(
            inbound: chatRequest.forwardedSessionID,
            bodySessionID: chatRequest.sessionId,
            request: chatRequest
        )
        if !isPinned(ConversationSessionKey.headerName, in: configured) {
            request.setValue(sessionID, forHTTPHeaderField: ConversationSessionKey.headerName)
        }
        if !isPinned(ConversationSessionKey.commandCodeHeaderName, in: configured) {
            request.setValue(
                ConversationSessionKey.providerSessionID(
                    sessionID, fallback: ConversationSessionKey.derived(for: chatRequest)
                ),
                forHTTPHeaderField: ConversationSessionKey.commandCodeHeaderName
            )
        }
    }

    private static func isPinned(_ header: String, in configured: [String: String]) -> Bool {
        configured.keys.contains { $0.caseInsensitiveCompare(header) == .orderedSame }
    }
}
