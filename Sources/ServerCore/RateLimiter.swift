import Foundation

public actor RateLimiter {
    private let maxRequests: Int
    private let windowSeconds: Double
    private var timestamps: [TimeInterval] = []

    public init(maxRequests: Int, windowSeconds: Double) {
        self.maxRequests = maxRequests
        self.windowSeconds = windowSeconds
    }

    public func allow() -> Bool {
        guard maxRequests > 0 else { return true }
        let now = Date.timeIntervalSinceReferenceDate
        let cutoff = now - windowSeconds
        timestamps.removeAll { $0 < cutoff }
        if timestamps.count >= maxRequests {
            return false
        }
        timestamps.append(now)
        return true
    }
}
