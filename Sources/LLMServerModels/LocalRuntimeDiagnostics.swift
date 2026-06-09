import Foundation

public struct LocalRuntimeDiagnostics: Codable, Sendable, Equatable {
    public let backendIdentifier: String
    public let streamMode: MLXStreamMode
    public let appliedWiredLimitMB: Int?

    public init(
        backendIdentifier: String,
        streamMode: MLXStreamMode,
        appliedWiredLimitMB: Int?
    ) {
        self.backendIdentifier = backendIdentifier
        self.streamMode = streamMode
        self.appliedWiredLimitMB = appliedWiredLimitMB
    }
}
