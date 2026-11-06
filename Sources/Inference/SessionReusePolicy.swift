import Foundation

public enum SessionReusePolicy {
    public enum Reason: String, Equatable, Sendable {
        case noKey
        case laneBusy
        case draftStrategy
        case thinkingBudget
        case media
    }

    public enum Decision: Equatable, Sendable {
        case reuse(key: String)
        case stateless(reason: Reason)
    }

    public static func decide(
        sessionKey: String?,
        hasTools: Bool,
        hasMedia: Bool,
        draftStrategy: DraftStrategy?,
        mtpBlockSize: Int?,
        thinkingBudgetTokens: Int?,
        slots: Int,
        laneAvailable: Bool
    ) -> Decision {
        if draftStrategy != nil {
            return .stateless(reason: .draftStrategy)
        }
        if thinkingBudgetTokens != nil {
            return .stateless(reason: .thinkingBudget)
        }
        if hasMedia {
            return .stateless(reason: .media)
        }
        guard let sessionKey, !sessionKey.isEmpty else {
            return .stateless(reason: .noKey)
        }
        guard laneAvailable else {
            return .stateless(reason: .laneBusy)
        }
        return .reuse(key: sessionKey)
    }
}
