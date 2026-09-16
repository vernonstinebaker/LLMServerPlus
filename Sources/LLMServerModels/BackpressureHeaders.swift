public struct BackpressureHeaders: Sendable {
    public let headers: [(String, String)]
    public let queueDepth: Int
    public let activeSlots: Int

    public init(queueDepth: Int, activeSlots: Int, queueCapacity: Int, slotCapacity: Int) {
        self.queueDepth = queueDepth
        self.activeSlots = activeSlots
        headers = [
            ("X-Queue-Depth", "\(queueDepth)"),
            ("X-Active-Slots", "\(activeSlots)"),
            ("X-Queue-Max", "\(queueCapacity)"),
            ("X-Max-Slots", "\(slotCapacity)")
        ]
    }

    public var retryAfterSeconds: Int {
        max(1, queueDepth / max(activeSlots, 1))
    }

    public var withRetryAfter: [(String, String)] {
        headers + [("Retry-After", "\(retryAfterSeconds)")]
    }
}

public extension ModelService {
    func backpressureHeaders() async -> BackpressureHeaders {
        let snapshot = await queueStatusSnapshot()
        return BackpressureHeaders(
            queueDepth: snapshot.queueDepth,
            activeSlots: snapshot.activeSlots,
            queueCapacity: snapshot.queueCapacity,
            slotCapacity: snapshot.slotCapacity
        )
    }
}
