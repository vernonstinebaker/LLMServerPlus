import Foundation

public enum ServerAutoStart: Sendable {
    public static let initialDelay: Duration = .seconds(1)
    public static let retryDelay: Duration = .seconds(2)
    public static let maxAttempts = 5

    public static func shouldAttempt(
        endpointReachable: Bool,
        isBusy: Bool,
        needsOnboarding: Bool
    ) -> Bool {
        !endpointReachable && !isBusy && !needsOnboarding
    }
}
