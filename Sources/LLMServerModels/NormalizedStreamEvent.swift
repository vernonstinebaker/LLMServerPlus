import Foundation

public enum NormalizedStreamEvent: Sendable, Equatable {
    case content(String)
    case reasoning(String)
    case toolInvocation(name: String, argsJSON: String)
    case finish(reason: String?)
}
