import Foundation

public struct MemoryDiagnostics: Codable, Sendable, Equatable {
    public let physicalMemoryBytes: Int64
    public let mlxMemoryCacheLimitBytes: Int?
    public let appliedWiredLimitMB: Int?
    public let limitation: String

    public init(
        physicalMemoryBytes: Int64,
        mlxMemoryCacheLimitBytes: Int?,
        appliedWiredLimitMB: Int?,
        limitation: String = "Process resident and peak memory are not tracked by the server."
    ) {
        self.physicalMemoryBytes = physicalMemoryBytes
        self.mlxMemoryCacheLimitBytes = mlxMemoryCacheLimitBytes
        self.appliedWiredLimitMB = appliedWiredLimitMB
        self.limitation = limitation
    }
}
