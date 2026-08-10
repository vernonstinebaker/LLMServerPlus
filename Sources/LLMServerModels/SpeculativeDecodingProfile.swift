import Foundation

public enum SpeculativeDecodingProfile: String, Codable, CaseIterable, Sendable {
    case off
    case auto
    case dflash
    case ddtree

    public var displayName: String {
        switch self {
        case .off: "Off"
        case .auto: "Auto"
        case .dflash: "DFlash"
        case .ddtree: "DDTree"
        }
    }
}
