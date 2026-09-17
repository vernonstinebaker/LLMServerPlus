import Foundation

public enum NormalizedStreamEvent: Sendable, Equatable {
    case content(String)
    case reasoning(String)
    case toolInvocation(name: String, argsJSON: String)
    /// A tool-call-shaped emission the runtime refused to execute. Surfaced
    /// so the outcome is explicit instead of silently dropped.
    case rejectedToolCall(reason: String, toolName: String?)
    case finish(reason: String?)
    case usage(promptTokens: Int, completionTokens: Int, cachedTokens: Int = 0, loopDetected: Bool = false)
}
