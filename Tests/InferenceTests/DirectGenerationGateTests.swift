import Foundation
@testable import Inference
import Testing

private actor AcquisitionLog {
    private(set) var events: [String] = []
    private(set) var active = 0
    private(set) var maxActive = 0

    func recordEnter(_ label: String) {
        active += 1
        maxActive = max(maxActive, active)
        events.append("enter:\(label)")
    }

    func recordExit(_ label: String) {
        active -= 1
        events.append("exit:\(label)")
    }
}

struct DirectGenerationGateTests {
    @Test("serializes concurrent callers in FIFO order")
    func serializesInFIFOOrder() async throws {
        let gate = DirectGenerationGate()
        let log = AcquisitionLog()

        let firstToken = try await gate.acquire()
        await log.recordEnter("1")

        let second = Task {
            let token = try await gate.acquire()
            await log.recordEnter("2")
            await log.recordExit("2")
            await gate.release(token: token)
        }
        try await Task.sleep(for: .milliseconds(25))

        let third = Task {
            let token = try await gate.acquire()
            await log.recordEnter("3")
            await log.recordExit("3")
            await gate.release(token: token)
        }
        try await Task.sleep(for: .milliseconds(25))

        #expect(await log.events == ["enter:1"])

        await log.recordExit("1")
        await gate.release(token: firstToken)

        try await second.value
        try await third.value

        #expect(await log.maxActive == 1)
        #expect(await log.events == ["enter:1", "exit:1", "enter:2", "exit:2", "enter:3", "exit:3"])
    }

    @Test("release is idempotent and ignores stale tokens")
    func releaseIgnoresStaleTokens() async throws {
        let gate = DirectGenerationGate()
        let firstToken = try await gate.acquire()
        await gate.release(token: firstToken)
        await gate.release(token: firstToken)

        let secondToken = try await gate.acquire()
        let entered = AcquisitionLog()

        let third = Task {
            let token = try await gate.acquire()
            await entered.recordEnter("3")
            await gate.release(token: token)
        }
        try await Task.sleep(for: .milliseconds(25))

        await gate.release(token: firstToken)
        try await Task.sleep(for: .milliseconds(25))
        #expect(await entered.events.isEmpty)

        await gate.release(token: secondToken)
        try await third.value
        #expect(await entered.events == ["enter:3"])
    }

    @Test("cancelled waiter throws CancellationError without blocking subsequent waiters")
    func cancelledWaiterDoesNotBlockNext() async throws {
        let gate = DirectGenerationGate()
        let firstToken = try await gate.acquire()

        let cancelledWaiter = Task { () throws -> UUID in
            try await gate.acquire()
        }
        try await Task.sleep(for: .milliseconds(25))
        cancelledWaiter.cancel()

        do {
            let unexpected = try await cancelledWaiter.value
            await gate.release(token: unexpected)
            Issue.record("Cancelled waiter should have thrown CancellationError")
        } catch is CancellationError {
            // Expected.
        }

        let nextAcquired = AcquisitionLog()
        let nextWaiter = Task {
            let token = try await gate.acquire()
            await nextAcquired.recordEnter("next")
            await gate.release(token: token)
        }
        try await Task.sleep(for: .milliseconds(25))
        #expect(await nextAcquired.events.isEmpty)

        await gate.release(token: firstToken)
        try await nextWaiter.value
        #expect(await nextAcquired.events == ["enter:next"])
    }
}
