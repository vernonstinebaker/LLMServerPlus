import Foundation

public struct RollingLatencyDiagnostics: Codable, Sendable, Equatable {
    public static let nonAuthoritativeLimitation =
        "Non-authoritative in-memory sample from recent completed local inference requests."

    public let sampleCount: Int
    public let windowCapacity: Int
    public let p50TTFTMs: Double?
    public let p95TTFTMs: Double?
    public let limitation: String

    public init(
        sampleCount: Int,
        windowCapacity: Int,
        p50TTFTMs: Double?,
        p95TTFTMs: Double?,
        limitation: String = RollingLatencyDiagnostics.nonAuthoritativeLimitation
    ) {
        self.sampleCount = sampleCount
        self.windowCapacity = windowCapacity
        self.p50TTFTMs = p50TTFTMs
        self.p95TTFTMs = p95TTFTMs
        self.limitation = limitation
    }

    public static func from(samples: [Double], windowCapacity: Int) -> RollingLatencyDiagnostics {
        RollingLatencyDiagnostics(
            sampleCount: samples.count,
            windowCapacity: windowCapacity,
            p50TTFTMs: PercentileCalculator.p50(samples),
            p95TTFTMs: PercentileCalculator.p95(samples)
        )
    }

    private enum CodingKeys: String, CodingKey {
        case sampleCount, windowCapacity, p50TTFTMs, p95TTFTMs, limitation
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sampleCount = try container.decodeIfPresent(Int.self, forKey: .sampleCount) ?? 0
        windowCapacity = try container.decodeIfPresent(Int.self, forKey: .windowCapacity) ?? 0
        p50TTFTMs = try container.decodeIfPresent(Double.self, forKey: .p50TTFTMs)
        p95TTFTMs = try container.decodeIfPresent(Double.self, forKey: .p95TTFTMs)
        limitation = try container.decodeIfPresent(String.self, forKey: .limitation)
            ?? RollingLatencyDiagnostics.nonAuthoritativeLimitation
    }
}
