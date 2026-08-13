import Foundation

public struct AppLaunchState: Codable, Equatable, Sendable {
    public var hasCompletedOnboarding: Bool
    public var launchAtLogin: Bool

    public init(hasCompletedOnboarding: Bool = false, launchAtLogin: Bool = false) {
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.launchAtLogin = launchAtLogin
    }
}
