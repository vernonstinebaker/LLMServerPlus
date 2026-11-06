import Foundation

public enum SessionKeyResolver {
    public struct Policy: Sendable, Equatable {
        public var implicitFromUser: Bool
        public var implicitFromPrefix: Bool

        public init(implicitFromUser: Bool, implicitFromPrefix: Bool) {
            self.implicitFromUser = implicitFromUser
            self.implicitFromPrefix = implicitFromPrefix
        }
    }

    public static func resolve(
        explicit: String?,
        user: String?,
        cacheHint: String?,
        policy: Policy
    ) -> String? {
        if let explicit, !explicit.isEmpty {
            return explicit
        }
        if policy.implicitFromUser, let user, !user.isEmpty {
            return "user:\(user)"
        }
        if policy.implicitFromPrefix, let cacheHint, !cacheHint.isEmpty {
            return "prefix:\(cacheHint)"
        }
        return nil
    }
}
