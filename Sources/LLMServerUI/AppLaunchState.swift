import Foundation

public struct AppLaunchState: Codable, Equatable, Sendable {
    public var hasCompletedOnboarding: Bool

    public init(hasCompletedOnboarding: Bool = false) {
        self.hasCompletedOnboarding = hasCompletedOnboarding
    }
}
