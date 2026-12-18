import LLMServerModels
import NIOHTTP1

/// Resolves the inbound per-conversation session id from the client headers.
///
/// OpenCode sends the same stable id under several aliases
/// (`x-opencode-session`, `x-opencode-session-id`, `x-session-id`,
/// `x-session-affinity`); any of them identifies the conversation. The
/// remaining names are the session headers Command Code's Provider API
/// reads from other coding agents.
public enum ConversationSessionHeader {
    public static let aliasNames = [
        "x-opencode-session-id",
        "x-session-id",
        "x-session-affinity",
        ConversationSessionKey.commandCodeHeaderName,
        "x-claude-code-session-id",
        "session-id",
        "session_id",
        "agent-session-id",
        "x-deepseek-harness-session-id"
    ]

    public static func resolve(_ headers: HTTPHeaders) -> String? {
        if let canonical = headerValue(headers, ConversationSessionKey.headerName) {
            return canonical
        }
        for name in aliasNames {
            if let value = headerValue(headers, name) {
                return value
            }
        }
        return nil
    }

    private static func headerValue(_ headers: HTTPHeaders, _ name: String) -> String? {
        guard
            let value = headers.first(name: name),
            !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return value
    }
}
