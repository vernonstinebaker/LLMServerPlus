import Foundation

public actor MetalGate {
    private var active = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func enter() async {
        guard active else {
            active = true
            return
        }

        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    public func exit() {
        guard !waiters.isEmpty else {
            active = false
            return
        }

        let waiter = waiters.removeFirst()
        waiter.resume()
    }

    public func withAccess<T: Sendable>(_ operation: @Sendable () async throws -> T) async rethrows -> T {
        await enter()
        defer { exit() }
        return try await operation()
    }
}

#if DEBUG
    extension MetalGate {
        // periphery:ignore
        func _testWaiterCount() -> Int {
            waiters.count
        }

        // periphery:ignore
        func _testIsActive() -> Bool {
            active
        }
    }
#endif
