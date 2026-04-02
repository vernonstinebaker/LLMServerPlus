import Testing
import Foundation
import LLMServerCLI
import LLMServerModels

@Suite("ServerProcessState Tests")
struct ServerProcessStateTests {

    private func tmpPath() -> String {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("sps-\(UUID().uuidString).json").path
    }

    @Test("claim creates file and returns true when no file exists")
    func claimNoFile() throws {
        let path = tmpPath()
        defer { try? ServerProcessState.remove(at: path) }

        let state = ServerProcessState(pid: getpid(), host: "127.0.0.1", port: 9100, modelsDirectory: "/tmp")
        let result = try state.claim(to: path)

        #expect(result == true)
        #expect(FileManager.default.fileExists(atPath: path))
        let loaded = try ServerProcessState.load(from: path).get()
        #expect(loaded.pid == getpid())
    }

    @Test("claim with matching pid overwrites and returns true")
    func claimSamePid() throws {
        let path = tmpPath()
        defer { try? ServerProcessState.remove(at: path) }

        let pid = getpid()
        let state = ServerProcessState(pid: pid, host: "127.0.0.1", port: 9101, modelsDirectory: "/tmp")
        try state.save(to: path)

        let result = try state.claim(to: path)

        #expect(result == true)
        let loaded = try ServerProcessState.load(from: path).get()
        #expect(loaded.pid == pid)
    }

    @Test("claim with different running pid returns false without overwriting")
    func claimDifferentRunningPid() throws {
        let path = tmpPath()
        defer { try? ServerProcessState.remove(at: path) }

        let existing = ServerProcessState(pid: 1, host: "127.0.0.1", port: 9102, modelsDirectory: "/tmp")
        try existing.save(to: path)

        let claimant = ServerProcessState(pid: getpid(), host: "127.0.0.1", port: 9102, modelsDirectory: "/tmp")
        let result = try claimant.claim(to: path)

        #expect(result == false)
        let loaded = try ServerProcessState.load(from: path).get()
        #expect(loaded.pid == 1)
    }

    @Test("claim with dead pid replaces file and returns true")
    func claimDeadPid() throws {
        let path = tmpPath()
        defer { try? ServerProcessState.remove(at: path) }

        let deadPid: Int32 = 2_147_483_647
        let existing = ServerProcessState(pid: deadPid, host: "127.0.0.1", port: 9103, modelsDirectory: "/tmp")
        try existing.save(to: path)

        let claimant = ServerProcessState(pid: getpid(), host: "127.0.0.1", port: 9103, modelsDirectory: "/tmp")
        let result = try claimant.claim(to: path)

        #expect(result == true)
        let loaded = try ServerProcessState.load(from: path).get()
        #expect(loaded.pid == getpid())
    }

    @Test("removeIfOwnedByProcess removes only when pid matches")
    func removeIfOwnedByProcess() throws {
        let path = tmpPath()
        defer { try? ServerProcessState.remove(at: path) }

        let state = ServerProcessState(pid: getpid(), host: "127.0.0.1", port: 9104, modelsDirectory: "/tmp")
        try state.save(to: path)

        try ServerProcessState.removeIfOwnedByProcess(1, at: path)
        #expect(FileManager.default.fileExists(atPath: path))

        try ServerProcessState.removeIfOwnedByProcess(getpid(), at: path)
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test("isProcessRunning returns true for current process")
    func isProcessRunningCurrentPid() {
        #expect(ServerProcessState.isProcessRunning(getpid()))
    }

    @Test("isProcessRunning returns false for non-existent pid")
    func isProcessRunningDeadPid() {
        #expect(!ServerProcessState.isProcessRunning(2_147_483_647))
    }
}
