import Foundation
import LLMServerCLI
import LLMServerModels
import Testing

struct ServerLogStoreTests {
    @Test("rotateIfNeeded does nothing when log is under threshold")
    func noRotateUnderThreshold() throws {
        let dir = makeTempLogDir()
        let logURL = dir.appendingPathComponent("server.log")
        try Data("small content".utf8).write(to: logURL)

        ServerLogStore.rotateIfNeeded(logURL: logURL, maxBytes: 1_000_000)

        #expect(FileManager.default.fileExists(atPath: logURL.path))
        #expect(
            !FileManager.default.fileExists(
                atPath: logURL
                    .deletingLastPathComponent()
                    .appendingPathComponent("server.log.1").path
            )
        )
    }

    @Test("rotateIfNeeded renames log to .1 when over threshold")
    func rotatesOverThreshold() throws {
        let dir = makeTempLogDir()
        let logURL = dir.appendingPathComponent("server.log")
        let rotatedURL = dir.appendingPathComponent("server.log.1")
        let payload = String(repeating: "x", count: 200)
        try Data(payload.utf8).write(to: logURL)

        ServerLogStore.rotateIfNeeded(logURL: logURL, maxBytes: 100)

        #expect(!FileManager.default.fileExists(atPath: logURL.path))
        #expect(FileManager.default.fileExists(atPath: rotatedURL.path))
        let rotated = try String(contentsOf: rotatedURL, encoding: .utf8)
        #expect(rotated == payload)
    }

    @Test("rotateIfNeeded replaces existing .1 when rotating")
    func replacesExistingRotated() throws {
        let dir = makeTempLogDir()
        let logURL = dir.appendingPathComponent("server.log")
        let rotatedURL = dir.appendingPathComponent("server.log.1")
        try Data("old backup".utf8).write(to: rotatedURL)
        let payload = String(repeating: "y", count: 200)
        try Data(payload.utf8).write(to: logURL)

        ServerLogStore.rotateIfNeeded(logURL: logURL, maxBytes: 100)

        #expect(!FileManager.default.fileExists(atPath: logURL.path))
        let rotated = try String(contentsOf: rotatedURL, encoding: .utf8)
        #expect(rotated == payload)
    }

    @Test("rotateIfNeeded does nothing when log file is missing")
    func noRotateMissingFile() {
        let dir = makeTempLogDir()
        let logURL = dir.appendingPathComponent("server.log")

        ServerLogStore.rotateIfNeeded(logURL: logURL, maxBytes: 1)

        #expect(!FileManager.default.fileExists(atPath: logURL.path))
    }

    @Test("recentLines returns empty when no log file")
    func recentLinesEmpty() {
        let dir = makeTempLogDir()
        let logURL = dir.appendingPathComponent("server.log")

        let lines = ServerLogStore.recentLines(logURL: logURL, maxLines: 10)

        #expect(lines.isEmpty)
    }

    @Test("recentLines returns last N lines")
    func recentLinesTail() throws {
        let dir = makeTempLogDir()
        let logURL = dir.appendingPathComponent("server.log")
        let payload = (1 ... 10).map { "line \($0)" }.joined(separator: "\n")
        try Data(payload.utf8).write(to: logURL)

        let lines = ServerLogStore.recentLines(logURL: logURL, maxLines: 3)

        #expect(lines == ["line 8", "line 9", "line 10"])
    }

    @Test("recentLines returns all when fewer than max")
    func recentLinesFewerThanMax() throws {
        let dir = makeTempLogDir()
        let logURL = dir.appendingPathComponent("server.log")
        try Data("only\ntwo".utf8).write(to: logURL)

        let lines = ServerLogStore.recentLines(logURL: logURL, maxLines: 10)

        #expect(lines == ["only", "two"])
    }

    @Test("defaultLogURL derives from ServerConfig.configDirectory")
    func defaultLogURLUsesConfigDirectory() {
        let expected = URL(fileURLWithPath: ServerConfig.configDirectory)
            .appendingPathComponent("server.log")
        #expect(ServerLogStore.defaultLogURL == expected)
    }

    private func makeTempLogDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("llm-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
