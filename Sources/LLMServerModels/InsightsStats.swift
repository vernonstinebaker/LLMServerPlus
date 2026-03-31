import Foundation

public struct InsightsStats: Sendable {
    public let totalRequests: Int
    public let successCount: Int
    public let totalCompletionTokens: Int
    public let totalPromptTokens: Int
    public let avgTokensPerSecond: Double?
    public let topModel: String?
    public let topModelCount: Int
    public let successRate: Double?
    public let trackingSince: Date?
    public let speedSampleCount: Int

    public init(entries: [RequestLogEntry]) {
        let total = entries.count
        totalRequests = total
        successCount = entries.filter { (200..<300).contains($0.statusCode) }.count
        totalCompletionTokens = entries.compactMap(\.completionTokens).reduce(0, +)
        totalPromptTokens = entries.compactMap(\.promptTokens).reduce(0, +)
        let speeds = entries.compactMap(\.tokensPerSecond)
        speedSampleCount = speeds.count
        avgTokensPerSecond = speeds.isEmpty ? nil : speeds.reduce(0, +) / Double(speeds.count)
        let topEntry = Dictionary(grouping: entries.compactMap(\.model), by: { $0 })
            .max(by: { $0.value.count < $1.value.count })
        topModel = topEntry?.key
        topModelCount = topEntry?.value.count ?? 0
        successRate = total > 0 ? Double(successCount) / Double(total) * 100 : nil
        trackingSince = entries.map(\.timestamp).min()
    }

    public static func formatTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000) }
        return "\(count)"
    }
}
