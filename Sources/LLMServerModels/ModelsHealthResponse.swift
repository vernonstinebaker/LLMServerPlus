import Foundation

public struct LocalModelsHealthResponse: Codable, Sendable {
    public let accessible: Bool
    public let directory: String
    public let modelCount: Int

    public init(accessible: Bool, directory: String, modelCount: Int) {
        self.accessible = accessible
        self.directory = directory
        self.modelCount = modelCount
    }
}

public struct RemoteModelsHealthResponse: Codable, Sendable {
    public let modelCount: Int

    public init(modelCount: Int) {
        self.modelCount = modelCount
    }
}
