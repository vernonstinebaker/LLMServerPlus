import Foundation

public enum SpeculativeDecodingLimits {
    public static let minBlockSize = 1
    public static let maxBlockSize = 16
    public static let defaultBlockSize = 4

    public static func clampBlockSize(_ value: Int) -> Int {
        min(maxBlockSize, max(minBlockSize, value))
    }
}
