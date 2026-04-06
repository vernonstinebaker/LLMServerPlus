import Foundation

public enum InsightsSortColumn: String, CaseIterable, Sendable {
    case date, model, prompt, completion, speed, status
}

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
        successCount = entries.count(where: { (200 ..< 300).contains($0.statusCode) })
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
        if count >= 1000 { return String(format: "%.1fK", Double(count) / 1000) }
        return "\(count)"
    }

    private static func compareOptional<T: Comparable>(_ a: T?, _ b: T?, ascending: Bool) -> Bool {
        switch (a, b) {
        case let (lhs?, rhs?): return ascending ? lhs < rhs : lhs > rhs
        case (nil, _?): return false
        case (_?, nil): return true
        case (nil, nil): return false
        }
    }

    public static func sort(
        _ entries: [RequestLogEntry],
        by column: InsightsSortColumn,
        ascending: Bool
    ) -> [RequestLogEntry] {
        entries.sorted { a, b in
            switch column {
            case .date: return ascending ? a.timestamp < b.timestamp : a.timestamp > b.timestamp
            case .model: return compareOptional(a.model, b.model, ascending: ascending)
            case .prompt: return compareOptional(a.promptTokens, b.promptTokens, ascending: ascending)
            case .completion: return compareOptional(a.completionTokens, b.completionTokens, ascending: ascending)
            case .speed: return compareOptional(a.tokensPerSecond, b.tokensPerSecond, ascending: ascending)
            case .status: return ascending ? a.statusCode < b.statusCode : a.statusCode > b.statusCode
            }
        }
    }

    public static func filter(
        _ entries: [RequestLogEntry],
        byModel model: String?
    ) -> [RequestLogEntry] {
        guard let model else { return entries }
        return entries.filter { $0.model == model }
    }

    public static func availableModels(in entries: [RequestLogEntry]) -> [String] {
        Array(Set(entries.compactMap(\.model))).sorted()
    }
}
