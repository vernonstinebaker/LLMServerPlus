import Foundation
import Testing
import LLMServerModels
@testable import ServerCore

@Suite("RequestLogStore Tests")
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

    @Test("clear removes all entries")
    func clearRemovesEntries() async {
        let store = RequestLogStore()
        await store.append(RequestLogEntry(method: "POST", path: "/v1/chat/completions", statusCode: 200, durationMs: 100))
        await store.clear()
        let entries = await store.allEntries()
        #expect(entries.isEmpty)
    }

    @Test("maxEntries cap is enforced")
    func maxEntriesCap() async {
        let store = RequestLogStore(maxEntries: 5)
        for i in 0..<10 {
            await store.append(RequestLogEntry(method: "GET", path: "/\(i)", statusCode: 200, durationMs: 1))
        }
        let entries = await store.allEntries()
        #expect(entries.count == 5)
        #expect(entries[0].path == "/5")
        #expect(entries[4].path == "/9")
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
    }

    @Test("logClear route is recognized")
    func logClearRoute() {
        let route = Router.route(method: .DELETE, path: "/log")
        #expect(route == .logClear)
    }
}
