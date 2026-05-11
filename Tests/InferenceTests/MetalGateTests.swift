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

    @Test("exit hands off to one queued waiter at a time")
    func exitHandsOffToOneQueuedWaiter() async throws {
        let gate = MetalGate()
        let blocker = EntryBlocker()

        await gate.enter()

        let firstTask = Task {
            await gate.enter()
            await blocker.entered("first")
            await gate.exit()
        }
        let secondTask = Task {
            await gate.enter()
            await blocker.entered("second")
            await gate.exit()
        }

        await waitForWaiterCount(gate, count: 2)
        #expect(await gate._testWaiterCount() == 2)
        #expect(await gate._testIsActive())

        await gate.exit()

        await waitForEntryCount(blocker, count: 1)
        let firstEntry = try #require(await blocker.entries().first)
        #expect(await blocker.entries().count == 1)
        #expect(["first", "second"].contains(firstEntry))
        #expect(await gate._testWaiterCount() == 1)
        #expect(await gate._testIsActive())

        await blocker.release(firstEntry)
        if firstEntry == "first" {
            await firstTask.value
        } else {
            await secondTask.value
        }

        await waitForEntryCount(blocker, count: 2)
        let entries = await blocker.entries()
        #expect(Set(entries) == Set(["first", "second"]))

        let secondEntry = firstEntry == "first" ? "second" : "first"

        await blocker.release(secondEntry)
        if secondEntry == "first" {
            await firstTask.value
        } else {
            await secondTask.value
        }
        #expect(await gate._testWaiterCount() == 0)
        #expect(await !gate._testIsActive())
    }
}

private func waitForWaiterCount(_ gate: MetalGate, count: Int) async {
    for _ in 0 ..< 200 {
        if await gate._testWaiterCount() >= count { return }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
}

private func waitForEntryCount(_ blocker: EntryBlocker, count: Int) async {
    for _ in 0 ..< 200 {
        if await blocker.entries().count >= count { return }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
}

private actor EntryBlocker {
    private var recordedEntries: [String] = []
    private var continuations: [String: CheckedContinuation<Void, Never>] = [:]

    func entered(_ id: String) async {
        recordedEntries.append(id)
        await withCheckedContinuation { continuation in
            continuations[id] = continuation
        }
    }

    func release(_ id: String) {
        continuations.removeValue(forKey: id)?.resume()
    }

    func entries() -> [String] {
        recordedEntries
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
