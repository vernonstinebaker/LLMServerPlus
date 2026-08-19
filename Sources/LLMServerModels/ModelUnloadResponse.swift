import Foundation

public struct ModelUnloadResponse: Codable, Sendable, Equatable {
    public let unloaded: [String]

    public init(unloaded: [String]) {
        self.unloaded = unloaded
    }
}

public enum ModelUnloadError: Error, Sendable, Equatable {
    case inferenceBusy
}
