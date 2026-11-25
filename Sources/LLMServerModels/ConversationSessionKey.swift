import CryptoKit
import Foundation

public enum ConversationSessionKey {
    public static let headerName = "x-opencode-session"

    public static func resolve(
        inbound: String?,
        bodySessionID: String?,
        request: OpenAIModels.ChatCompletionRequest
    ) -> String {
        if let inbound, !inbound.isEmpty {
            return inbound
        }
        if let bodySessionID, !bodySessionID.isEmpty {
            return bodySessionID
        }
        return derived(for: request)
    }

    /// Stable for every turn of a conversation: the key covers the model,
    /// the system messages, and the first user message, all of which stay
    /// fixed as the transcript grows.
    public static func derived(for request: OpenAIModels.ChatCompletionRequest) -> String {
        var components = [request.model]
        for message in request.messages where message.role == "system" {
            components.append(text(of: message.content))
        }
        if let firstUser = request.messages.first(where: { $0.role == "user" }) {
            components.append(text(of: firstUser.content))
        }
        let material = components.joined(separator: "\u{1F}")
        let digest = SHA256.hash(data: Data(material.utf8))
        let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "llmserverplus-\(hex)"
    }

    private static func text(of content: OpenAIModels.MessageContent?) -> String {
        switch content {
        case let .text(text):
            text
        case let .parts(parts):
            parts.compactMap(\.text).joined(separator: "\u{1F}")
        case nil:
            ""
        }
    }
}
