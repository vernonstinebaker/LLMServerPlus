import Foundation

public enum PercentileCalculator {
    public static func p50(_ samples: [Double]) -> Double? {
        let sorted = samples.sorted()
        guard !sorted.isEmpty else { return nil }
        return sorted[sorted.count / 2]
    }

    public static func p95(_ samples: [Double]) -> Double? {
        let sorted = samples.sorted()
        guard !sorted.isEmpty else { return nil }
        return sorted[Int(Double(sorted.count) * 0.95)]
    }

    public static func p99(_ samples: [Double]) -> Double? {
        let sorted = samples.sorted()
        guard !sorted.isEmpty else { return nil }
        return sorted[Int(Double(sorted.count) * 0.99)]
    }
}
