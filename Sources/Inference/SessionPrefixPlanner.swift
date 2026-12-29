import Foundation

/// Identity of one chat message for carried-session reconciliation.
public struct SessionMessageSignature: Equatable, Sendable {
    public struct ToolCallIdentity: Equatable, Sendable {
        // periphery:ignore
        public let name: String
        // periphery:ignore
        public let argumentsJSON: String

        public init(name: String, argumentsJSON: String) {
            self.name = name
            self.argumentsJSON = Self.canonicalizeJSON(argumentsJSON)
        }

        private static func canonicalizeJSON(_ raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard
                let data = trimmed.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data),
                JSONSerialization.isValidJSONObject(object),
                let canonical = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
                let string = String(data: canonical, encoding: .utf8) else
            {
                return trimmed
            }
            return string
        }
    }

    // periphery:ignore
    public let role: String
    // periphery:ignore
    public let content: String
    // periphery:ignore
    public let imageCount: Int
    // periphery:ignore
    public let videoCount: Int
    // periphery:ignore
    public let audioCount: Int
    // periphery:ignore
    public let hasTool: Bool
    // periphery:ignore
    public let toolCalls: [ToolCallIdentity]?
    // periphery:ignore
    public let toolResultName: String?

    public init(
        role: String,
        content: String,
        imageCount: Int = 0,
        videoCount: Int = 0,
        audioCount: Int = 0,
        hasTool: Bool = false,
        toolCalls: [ToolCallIdentity]? = nil,
        toolResultName: String? = nil
    ) {
        self.role = role
        self.content = content
        self.imageCount = imageCount
        self.videoCount = videoCount
        self.audioCount = audioCount
        self.hasTool = hasTool
        self.toolCalls = toolCalls
        self.toolResultName = toolResultName
    }
}

/// Decides whether an incoming transcript extends the transcript a carried
/// session already represents.
///
/// The session is only reused when the incoming messages begin with the exact
/// recorded history; a diverged or rewritten transcript rebuilds instead of
/// serving a stale KV prefix.
public enum SessionPrefixPlanner {
    /// Index of the first new message, or `nil` when the incoming transcript
    /// does not extend the recorded one.
    public static func suffixStart(
        previous: [SessionMessageSignature],
        incoming: [SessionMessageSignature]
    ) -> Int? {
        guard
            !previous.isEmpty, incoming.count > previous.count,
            incoming.prefix(previous.count).elementsEqual(previous) else { return nil }
        return previous.count
    }
}
