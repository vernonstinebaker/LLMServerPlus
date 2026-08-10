import Foundation

public struct BenchmarkDiagnostics: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable {
        case available
        case noResult = "no_result"
        case unavailable
    }

    public let status: Status
    public let latest: BenchmarkSummary?
    public let message: String

    public init(status: Status, latest: BenchmarkSummary? = nil, message: String) {
        self.status = status
        self.latest = latest
        self.message = message
    }

    public static let noResult = Self(
        status: .noResult,
        message: "No server-authored benchmark result is available. Run the benchmark harness for artifacts."
    )
}
