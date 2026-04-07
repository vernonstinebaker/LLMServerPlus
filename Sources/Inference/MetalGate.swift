import Foundation

public actor MetalGate {
    private var active = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func enter() async {
        while active {
            await withCheckedContinuation { continuation in
                if active {
                    waiters.append(continuation)
                } else {
                    continuation.resume()
                }
            }
        }

        active = true
    }

    public func exit() {
        active = false
        let pendingWaiters = waiters
        waiters.removeAll()
        for waiter in pendingWaiters {
            waiter.resume()
        }
    }

    public func withAccess<T: Sendable>(_ operation: @Sendable () async throws -> T) async rethrows -> T {
        await enter()
        defer { exit() }
        return try await operation()
    }
}
