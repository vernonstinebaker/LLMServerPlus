import Darwin
import Foundation
@testable import LLMServerCLI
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

    @Test("prepareLogFile creates missing file with 0600 permissions")
    func prepareLogFileCreatesPrivateFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("llm-log-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let logURL = dir.appendingPathComponent("server.log")

        DetachedServerController.prepareLogFile(at: logURL)

        #expect(FileManager.default.fileExists(atPath: logURL.path))
        let attrs = try FileManager.default.attributesOfItem(atPath: logURL.path)
        let permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(permissions == 0o600)
    }

    @Test("prepareLogFile preserves existing log contents without truncation")
    func prepareLogFileDoesNotTruncateExistingFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("llm-log-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let logURL = dir.appendingPathComponent("server.log")
        try Data("prior-entry\n".utf8).write(to: logURL)

        DetachedServerController.prepareLogFile(at: logURL)

        let contents = try String(contentsOf: logURL, encoding: .utf8)
        #expect(contents == "prior-entry\n")
    }

    @Test("terminateAndWait escalates to SIGKILL when child ignores SIGTERM")
    func terminateAndWaitEscalatesToSigkill() async throws {
        let process = Process()
        let readyPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "trap '' TERM; echo ready; exec /bin/sleep 30"]
        process.standardOutput = readyPipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            if process.isRunning, process.processIdentifier > 0 {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        _ = readyPipe.fileHandleForReading.availableData

        await DetachedServerController.terminateAndWait(process: process, graceAttempts: 2)

        #expect(!process.isRunning)
        #expect(process.terminationReason == .uncaughtSignal)
        #expect(process.terminationStatus == SIGKILL)
    }
}
