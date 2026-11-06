import Foundation

/// Identity of one chat message for carried-session reconciliation.
public struct SessionMessageSignature: Equatable, Sendable {
    public struct ToolCallIdentity: Equatable, Sendable {
        public let name: String
        public let argumentsJSON: String

        public init(name: String, argumentsJSON: String) {
            self.name = name
            self.argumentsJSON = argumentsJSON
        }
    }

    public let role: String
    public let content: String
    public let imageCount: Int
    public let videoCount: Int
    public let audioCount: Int
    public let hasTool: Bool
    public let toolCalls: [ToolCallIdentity]?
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
