import Foundation
import LLMServerCLI
import os
import Testing

struct DetachedServerHandleTests {
    @Test("waitForTermination returns exit status 0 from successful process")
    func exitStatusZero() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let box = OSAllocatedUnfairLock(initialState: Int32?.none)
        process.terminationHandler = { proc in
            box.withLock { $0 = proc.terminationStatus }
        }
        try process.run()

        let handle = DetachedServerHandle(
            stop: {
                if process.isRunning {
                    process.terminate()
                }
            },
            waitForTermination: { process.waitUntilExit() },
            terminationStatus: { box.withLock { $0 } }
        )

        await handle.waitForTermination()
        #expect(handle.terminationStatus == 0)
    }

    @Test("non-zero exit status is reported")
    func nonZeroExitStatus() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "exit 42"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let box = OSAllocatedUnfairLock(initialState: Int32?.none)
        process.terminationHandler = { proc in
            box.withLock { $0 = proc.terminationStatus }
        }
        try process.run()

        let handle = DetachedServerHandle(
            stop: {
                if process.isRunning {
                    process.terminate()
                }
            },
            waitForTermination: { process.waitUntilExit() },
            terminationStatus: { box.withLock { $0 } }
        )

        await handle.waitForTermination()
        #expect(handle.terminationStatus == 42)
    }

    @Test("terminationStatus is nil before process terminates")
    func statusNilBeforeTermination() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["5"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let box = OSAllocatedUnfairLock(initialState: Int32?.none)
        process.terminationHandler = { proc in
            box.withLock { $0 = proc.terminationStatus }
        }
        try process.run()
        defer {
            if process.isRunning {
                process.terminate()
            }
        }

        let handle = DetachedServerHandle(
            stop: {
                if process.isRunning {
                    process.terminate()
                }
            },
            waitForTermination: { process.waitUntilExit() },
            terminationStatus: { box.withLock { $0 } }
        )

        #expect(handle.terminationStatus == nil)
        process.terminate()
        await handle.waitForTermination()
        #expect(handle.terminationStatus != nil)
    }

    @Test("default terminationStatus is nil when not provided")
    func defaultNilStatus() async {
        let handle = DetachedServerHandle(
            stop: {},
            waitForTermination: {}
        )
        await handle.waitForTermination()
        #expect(handle.terminationStatus == nil)
    }
}
