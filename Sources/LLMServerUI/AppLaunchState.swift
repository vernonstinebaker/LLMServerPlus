import Foundation

public struct AppLaunchState: Codable, Equatable, Sendable {
    public var hasCompletedOnboarding: Bool
    public var launchAtLogin: Bool

    public init(hasCompletedOnboarding: Bool = false, launchAtLogin: Bool = false) {
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.launchAtLogin = launchAtLogin
    }

    private enum CodingKeys: String, CodingKey {
        case hasCompletedOnboarding, launchAtLogin
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasCompletedOnboarding = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
    }
}
