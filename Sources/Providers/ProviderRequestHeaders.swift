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
        let pinnedSession = configured.keys.contains {
            $0.caseInsensitiveCompare(ConversationSessionKey.headerName) == .orderedSame
        }
        guard !pinnedSession else { return }
        let sessionID = ConversationSessionKey.resolve(
            inbound: chatRequest.forwardedSessionID,
            bodySessionID: chatRequest.sessionId,
            request: chatRequest
        )
        request.setValue(sessionID, forHTTPHeaderField: ConversationSessionKey.headerName)
    }
}
