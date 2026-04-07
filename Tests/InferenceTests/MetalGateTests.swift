import Foundation
@testable import Inference
import Testing

struct MetalGateTests {
    @Test("access proceeds when idle")
    func accessProceedsWhenIdle() async {
        let gate = MetalGate()
        await gate.enter()
        await gate.exit()
    }

    @Test("second access waits for first access")
    func secondAccessWaitsForFirst() async {
        let gate = MetalGate()
        await gate.enter()

        let secondStarted = AtomicFlag()
        let secondTask = Task {
            await gate.enter()
            secondStarted.set()
            await gate.exit()
        }

        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(!secondStarted.value)

        await gate.exit()
        await secondTask.value
        #expect(secondStarted.value)
    }

    @Test("withAccess releases waiters after completion")
    func withAccessReleasesWaitersAfterCompletion() async {
        let gate = MetalGate()
        let firstEntered = AtomicFlag()
        let secondEntered = AtomicFlag()

        let firstTask = Task {
            await gate.withAccess {
                firstEntered.set()
                try? await Task.sleep(nanoseconds: 50_000_000)
                return ()
            }
        }

        while !firstEntered.value {
            await Task.yield()
        }

        let secondTask = Task {
            await gate.enter()
            secondEntered.set()
            await gate.exit()
        }

        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(!secondEntered.value)

        _ = await firstTask.result
        await secondTask.value
        #expect(secondEntered.value)
    }
}

private final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue = false

    var value: Bool {
        lock.withLock { storedValue }
    }

    func set() {
        lock.withLock { storedValue = true }
    }
}
