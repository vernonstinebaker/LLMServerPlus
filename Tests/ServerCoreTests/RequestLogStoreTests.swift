import Foundation
import LLMServerModels
@testable import ServerCore
import Testing

struct RequestLogStoreTests {
    @Test("append and retrieve entries")
    func appendAndRetrieve() async {
        let store = RequestLogStore()
        let entry = RequestLogEntry(method: "GET", path: "/v1/models", statusCode: 200, durationMs: 12.5)
        await store.append(entry)
        let entries = await store.allEntries()
        #expect(entries.count == 1)
        #expect(entries[0].method == "GET")
        #expect(entries[0].path == "/v1/models")
        #expect(entries[0].statusCode == 200)
        #expect(entries[0].durationMs == 12.5)
    }

    @Test("page returns newest-first entries with a deterministic cursor")
    func pageUsesCursorAndBoundedLimit() async {
        let store = RequestLogStore()
        for index in 0 ..< 4 {
            await store.append(RequestLogEntry(
                id: "entry-\(index)",
                method: "GET",
                path: "/\(index)",
                statusCode: 200,
                durationMs: 1
            ))
        }

        let first = await store.page(limit: 2)
        #expect(first.entries.map(\.id) == ["entry-3", "entry-2"])
        #expect(first.nextCursor == "entry-2")

        let second = await store.page(limit: 2, before: first.nextCursor)
        #expect(second.entries.map(\.id) == ["entry-1", "entry-0"])
        #expect(second.nextCursor == nil)
    }

    @Test("page clamps requests to the bounded maximum")
    func pageClampsLimit() async {
        let store = RequestLogStore()
        for index in 0 ..< RequestLogStore.maximumPageSize + 2 {
            await store.append(RequestLogEntry(method: "GET", path: "/\(index)", statusCode: 200, durationMs: 1))
        }

        let page = await store.page(limit: Int.max)
        #expect(page.entries.count == RequestLogStore.maximumPageSize)
        #expect(page.nextCursor != nil)
    }

    @Test("clear removes all entries")
    func clearRemovesEntries() async {
        let store = RequestLogStore()
        await store.append(RequestLogEntry(
            method: "POST",
            path: "/v1/chat/completions",
            statusCode: 200,
            durationMs: 100
        ))
        await store.clear()
        let entries = await store.allEntries()
        #expect(entries.isEmpty)
    }

    @Test("maxEntries cap is enforced")
    func maxEntriesCap() async {
        let store = RequestLogStore(maxEntries: 5)
        for i in 0 ..< 10 {
            await store.append(RequestLogEntry(method: "GET", path: "/\(i)", statusCode: 200, durationMs: 1))
        }
        let entries = await store.allEntries()
        #expect(entries.count == 5)
        #expect(entries[0].path == "/5")
        #expect(entries[4].path == "/9")
    }

    @Test("default maxEntries keeps a larger request history window")
    func defaultMaxEntriesCap() async {
        let store = RequestLogStore()
        let totalEntries = RequestLogStore.defaultMaxEntries + 10
        for i in 0 ..< totalEntries {
            await store.append(RequestLogEntry(method: "GET", path: "/\(i)", statusCode: 200, durationMs: 1))
        }

        let entries = await store.allEntries()
        #expect(entries.count == RequestLogStore.defaultMaxEntries)
        #expect(entries[0].path == "/10")
        #expect(entries[RequestLogStore.defaultMaxEntries - 1].path == "/\(totalEntries - 1)")
    }

    @Test("RequestLogEntry Codable round-trip with inference fields")
    func requestLogEntryCodable() throws {
        let now = Date()
        let entry = RequestLogEntry(
            id: "abc",
            timestamp: now,
            method: "POST",
            path: "/v1/messages",
            statusCode: 201,
            durationMs: 55.0,
            model: "mlx-community/gemma-3",
            promptTokens: 100,
            completionTokens: 250,
            tokensPerSecond: 45.5,
            finishReason: "stop"
        )
        let data = try JSONCoding.encode(entry)
        let decoded = try JSONCoding.decode(RequestLogEntry.self, from: data)
        #expect(decoded.id == "abc")
        #expect(decoded.method == "POST")
        #expect(decoded.path == "/v1/messages")
        #expect(decoded.statusCode == 201)
        #expect(decoded.durationMs == 55.0)
        #expect(decoded.model == "mlx-community/gemma-3")
        #expect(decoded.promptTokens == 100)
        #expect(decoded.completionTokens == 250)
        #expect(decoded.tokensPerSecond == 45.5)
        #expect(decoded.finishReason == "stop")
        #expect(decoded.queueWaitMs == nil)
    }

    @Test("RequestLogEntry Codable round-trip with queue wait")
    func requestLogEntryCodableWithQueueWait() throws {
        let entry = RequestLogEntry(
            method: "POST",
            path: "/v1/chat/completions",
            statusCode: 200,
            durationMs: 120.0,
            model: "test/model",
            queueWaitMs: 42.5
        )
        let decoded = try JSONCoding.decode(RequestLogEntry.self, from: JSONCoding.encode(entry))
        #expect(decoded.queueWaitMs == 42.5)
    }

    @Test("RequestLogEntry Codable round-trip without inference fields (backward compat)")
    func requestLogEntryCodableBackwardCompat() throws {
        let entry = RequestLogEntry(method: "GET", path: "/health", statusCode: 200, durationMs: 1.0)
        let data = try JSONCoding.encode(entry)
        let decoded = try JSONCoding.decode(RequestLogEntry.self, from: data)
        #expect(decoded.model == nil)
        #expect(decoded.promptTokens == nil)
        #expect(decoded.completionTokens == nil)
        #expect(decoded.tokensPerSecond == nil)
        #expect(decoded.finishReason == nil)
        #expect(decoded.queueWaitMs == nil)
    }

    @Test("logClear route is recognized")
    func logClearRoute() {
        let route = Router.route(method: .DELETE, path: "/log")
        #expect(route == .system(.logClear))
    }

    @Test("no file operations when logFileURL is nil")
    func noFileOperationsWithNilURL() async {
        let store = RequestLogStore()
        let entry = RequestLogEntry(method: "GET", path: "/health", statusCode: 200, durationMs: 1.0)
        await store.append(entry)
        let entries = await store.allEntries()
        #expect(entries.count == 1)
    }

    @Test("append writes entry to log file")
    func appendWritesEntryToFile() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-request-log-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = RequestLogStore(logFileURL: url)
        let entry = RequestLogEntry(method: "POST", path: "/v1/chat/completions", statusCode: 200, durationMs: 42.0)
        await store.append(entry)

        let fileContents = try String(contentsOf: url, encoding: .utf8)
        let lines = fileContents.components(separatedBy: "\n").filter { !$0.isEmpty }
        #expect(lines.count == 1)
        let decoded = try JSONCoding.decode(RequestLogEntry.self, from: Data(lines[0].utf8))
        #expect(decoded.method == "POST")
        #expect(decoded.path == "/v1/chat/completions")
    }

    @Test("init loads entries from existing file")
    func initLoadsEntriesFromFile() async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-request-log-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        let store1 = RequestLogStore(logFileURL: url)
        await store1.append(RequestLogEntry(method: "GET", path: "/a", statusCode: 200, durationMs: 1.0))
        await store1.append(RequestLogEntry(method: "GET", path: "/b", statusCode: 200, durationMs: 2.0))

        let store2 = RequestLogStore(logFileURL: url)
        let entries = await store2.allEntries()
        #expect(entries.count == 2)
        #expect(entries[0].path == "/a")
        #expect(entries[1].path == "/b")
    }

    @Test("init loads only last maxEntries lines from large file")
    func initLoadsOnlyLastMaxEntriesLines() async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-request-log-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        let writer = RequestLogStore(maxEntries: 100, logFileURL: url)
        for i in 0 ..< 10 {
            await writer.append(RequestLogEntry(method: "GET", path: "/\(i)", statusCode: 200, durationMs: 1.0))
        }

        let store = RequestLogStore(maxEntries: 3, logFileURL: url)
        let entries = await store.allEntries()
        #expect(entries.count == 3)
        #expect(entries[0].path == "/7")
        #expect(entries[2].path == "/9")
    }

    @Test("startup restores only the bounded JSONL suffix from a large file")
    func initRestoresBoundedSuffixFromLargeFile() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-request-log-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        let lineCount = 10000
        let lines = try (0 ..< lineCount).map { index in
            try JSONCoding.encodeString(RequestLogEntry(
                id: "entry-\(index)",
                method: "GET",
                path: "/\(index)",
                statusCode: 200,
                durationMs: 1
            ))
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)

        let store = RequestLogStore(maxEntries: 3, logFileURL: url)
        let entries = await store.allEntries()
        #expect(entries.map(\.id) == ["entry-9997", "entry-9998", "entry-9999"])

        await store.append(RequestLogEntry(
            id: "entry-10000",
            method: "GET",
            path: "/10000",
            statusCode: 200,
            durationMs: 1
        ))
        let compactedLines = try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n")
        #expect(compactedLines.count == 3)
    }

    @Test("clear removes the log file")
    func clearRemovesLogFile() async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-request-log-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = RequestLogStore(logFileURL: url)
        await store.append(RequestLogEntry(method: "GET", path: "/health", statusCode: 200, durationMs: 1.0))
        #expect(FileManager.default.fileExists(atPath: url.path))

        await store.clear()
        let entries = await store.allEntries()
        #expect(entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("malformed lines in file are skipped on load")
    func malformedLinesSkippedOnLoad() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-request-log-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        let goodEntry = RequestLogEntry(method: "GET", path: "/ok", statusCode: 200, durationMs: 1.0)
        let goodLine = try JSONCoding.encodeString(goodEntry)
        let content = "not-valid-json\n\(goodLine)\n{\"broken\":\n"
        try Data(content.utf8).write(to: url)

        let store = RequestLogStore(logFileURL: url)
        let entries = await store.allEntries()
        #expect(entries.count == 1)
        #expect(entries[0].path == "/ok")
    }

    @Test("compaction rewrites file when it exceeds maxEntries * 2 lines")
    func compactionRewritesFileWhenOversized() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-request-log-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = RequestLogStore(maxEntries: 3, logFileURL: url)
        for i in 0 ..< 7 {
            await store.append(RequestLogEntry(method: "GET", path: "/\(i)", statusCode: 200, durationMs: 1.0))
        }

        let fileContents = try String(contentsOf: url, encoding: .utf8)
        let lines = fileContents.components(separatedBy: "\n").filter { !$0.isEmpty }
        #expect(lines.count == 3)
    }

    @Test("archive mode preserves full persisted history")
    func archiveModePreservesPersistedHistory() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-request-log-archive-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = RequestLogStore(maxEntries: 3, logFileURL: url, shouldCompactPersistedFile: false)
        for i in 0 ..< 7 {
            await store.append(RequestLogEntry(method: "GET", path: "/\(i)", statusCode: 200, durationMs: 1.0))
        }

        let entries = await store.allEntries()
        #expect(entries.count == 3)
        #expect(entries[0].path == "/4")

        let fileContents = try String(contentsOf: url, encoding: .utf8)
        let lines = fileContents.components(separatedBy: "\n").filter { !$0.isEmpty }
        #expect(lines.count == 7)
    }

    @Test("file is created on first append when it does not exist")
    func fileCreatedOnFirstAppend() async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-request-log-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(!FileManager.default.fileExists(atPath: url.path))
        let store = RequestLogStore(logFileURL: url)
        await store.append(RequestLogEntry(method: "GET", path: "/health", statusCode: 200, durationMs: 1.0))
        #expect(FileManager.default.fileExists(atPath: url.path))
    }
}
