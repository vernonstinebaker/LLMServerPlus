import Testing
import NIOHTTP1
import NIOPosix
@testable import ServerCore

@Suite("Router Tests")
struct RouterTests {
    @Test("normalize strips API prefixes and query")
    func normalizePrefixes() {
        #expect(Router.normalize("/v1/chat/completions?stream=true") == "/chat/completions")
        #expect(Router.normalize("/api/models") == "/models")
        #expect(Router.normalize("/v1/api/messages") == "/messages")
        #expect(Router.normalize("/v1") == "/")
    }

    @Test("route matches supported endpoints")
    func routeMatchesEndpoints() {
        #expect(Router.route(method: .GET, path: "/") == .health)
        #expect(Router.route(method: .GET, path: "/health") == .health)
        #expect(Router.route(method: .GET, path: "/models") == .models)
        #expect(Router.route(method: .GET, path: "/mcp/status") == .mcpStatus)
        #expect(Router.route(method: .GET, path: "/mcp/tools") == .mcpTools)
        #expect(Router.route(method: .POST, path: "/chat/completions") == .chatCompletions)
        #expect(Router.route(method: .POST, path: "/messages") == .anthropicMessages)
        #expect(Router.route(method: .POST, path: "/mcp/call") == .mcpCall)
    }

    @Test("HEAD only matches health endpoints")
    func headOnlyForHealth() {
        #expect(Router.route(method: .HEAD, path: "/") == .head)
        #expect(Router.route(method: .HEAD, path: "/health") == .head)
        #expect(Router.route(method: .HEAD, path: "/models") == .notFound)
        #expect(Router.route(method: .HEAD, path: "/chat/completions") == .notFound)
    }

    @Test("event loop thread count is capped at 4")
    func eventLoopThreadCountCappedAt4() {
        #expect(LLMServer.eventLoopThreadCount() <= 4)
        #expect(LLMServer.eventLoopThreadCount() >= 1)
    }
}
