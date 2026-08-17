import Foundation

public enum SpeculativeDecodingProfile: String, Codable, CaseIterable, Sendable {
    case off
    case auto
    case mtp
    case dflash
    case ddtree

    public var displayName: String {
        switch self {
        case .off: "Off"
        case .auto: "Auto"
        case .mtp: "MTP"
        case .dflash: "DFlash"
        case .ddtree: "DDTree"
        }
    }
}
