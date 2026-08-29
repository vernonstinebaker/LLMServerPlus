import NIOHTTP1
import NIOPosix
@testable import ServerCore
import Testing

struct RouterTests {
    @Test("normalize strips API prefixes and query")
    func normalizePrefixes() {
        #expect(Router.normalize("/v1/chat/completions?stream=true") == "/chat/completions")
        #expect(Router.normalize("/api/models") == "/models")
        #expect(Router.normalize("/v1/api/messages") == "/messages")
        #expect(Router.normalize("/v1") == "/")
        #expect(Router.normalize("/v1beta/models/gemini-pro:generateContent") == "/models/gemini-pro:generateContent")
        #expect(Router
            .normalize("/v1beta/models/gemini-pro:streamGenerateContent") == "/models/gemini-pro:streamGenerateContent")
    }

    @Test("route matches supported endpoints")
    func routeMatchesEndpoints() {
        #expect(Router.route(method: .GET, path: "/") == .health)
        #expect(Router.route(method: .GET, path: "/health") == .health)
        #expect(Router.route(method: .GET, path: "/models") == .models)
        #expect(Router.route(method: .GET, path: "/mcp/status") == .mcpStatus)
        #expect(Router.route(method: .GET, path: "/mcp/tools") == .mcpTools)
        #expect(Router.route(method: .POST, path: "/embeddings") == .embeddings)
        #expect(Router.route(method: .POST, path: "/chat/completions") == .chatCompletions)
        #expect(Router.route(method: .POST, path: "/messages") == .anthropicMessages)
        #expect(Router.route(method: .POST, path: "/mcp/call") == .mcpCall)
        #expect(Router.route(method: .GET, path: "/log") == .log)
        #expect(Router.route(method: .GET, path: "/log/inference") == .inferenceLog)
    }

    @Test("HEAD only matches health endpoints")
    func headOnlyForHealth() {
        #expect(Router.route(method: .HEAD, path: "/") == .head)
        #expect(Router.route(method: .HEAD, path: "/health") == .head)
        #expect(Router.route(method: .HEAD, path: "/models") == .notFound)
        #expect(Router.route(method: .HEAD, path: "/chat/completions") == .notFound)
    }

    @Test("route matches Gemini generateContent with model name")
    func routeGeminiGenerateContent() {
        #expect(Router
            .route(method: .POST, path: "/models/gemini-pro:generateContent") ==
            .geminiGenerateContent(model: "gemini-pro"))
        #expect(Router
            .route(method: .POST, path: "/models/gemini-1.5-flash:generateContent") ==
            .geminiGenerateContent(model: "gemini-1.5-flash"))
    }

    @Test("route matches Gemini streamGenerateContent with model name")
    func routeGeminiStreamGenerateContent() {
        #expect(Router
            .route(method: .POST, path: "/models/gemini-pro:streamGenerateContent") ==
            .geminiStreamGenerateContent(model: "gemini-pro"))
        #expect(Router
            .route(method: .POST, path: "/models/gemini-2.0-flash:streamGenerateContent") ==
            .geminiStreamGenerateContent(model: "gemini-2.0-flash"))
    }

    @Test("Gemini routes return notFound for GET method")
    func geminiRoutesRequirePost() {
        #expect(Router.route(method: .GET, path: "/models/gemini-pro:generateContent") == .notFound)
        #expect(Router.route(method: .GET, path: "/models/gemini-pro:streamGenerateContent") == .notFound)
    }

    @Test("extractGeminiModel parses model from path")
    func extractGeminiModelParsing() {
        #expect(Router
            .extractGeminiModel("/models/gemini-pro:generateContent", suffix: ":generateContent") == "gemini-pro")
        #expect(Router
            .extractGeminiModel("/models/gemini-1.5-flash-001:generateContent", suffix: ":generateContent") ==
            "gemini-1.5-flash-001")
        #expect(Router.extractGeminiModel("/models/:generateContent", suffix: ":generateContent") == nil)
        #expect(Router.extractGeminiModel("/other/gemini-pro:generateContent", suffix: ":generateContent") == nil)
    }

    @Test("full Gemini URL round-trips through normalize then route")
    func geminiFullURLRoundTrip() {
        let path = Router.normalize("/v1beta/models/gemini-2.0-flash:generateContent")
        #expect(Router.route(method: .POST, path: path) == .geminiGenerateContent(model: "gemini-2.0-flash"))
    }

    @Test("event loop thread count is capped at 4")
    func eventLoopThreadCountCappedAt4() {
        #expect(LLMServer.eventLoopThreadCount() <= 4)
        #expect(LLMServer.eventLoopThreadCount() >= 1)
    }

    @Test("GET /queue/status routes to v1QueueStatus")
    func routeQueueStatus() {
        #expect(Router.route(method: .GET, path: "/queue/status") == .v1QueueStatus)
    }

    @Test("GET /diagnostics/cache routes to v1DiagnosticsCache")
    func routeDiagnosticsCache() {
        #expect(Router.route(method: .GET, path: "/diagnostics/cache") == .v1DiagnosticsCache)
        #expect(Router.normalize("/v1/diagnostics/cache") == "/diagnostics/cache")
        #expect(Router.route(method: .POST, path: "/diagnostics/cache") == .notFound)
    }

    @Test("GET /diagnostics/distributed routes to v1DiagnosticsDistributed")
    func routeDiagnosticsDistributed() {
        #expect(Router.route(method: .GET, path: "/diagnostics/distributed") == .v1DiagnosticsDistributed)
        #expect(Router.normalize("/v1/diagnostics/distributed") == "/diagnostics/distributed")
        #expect(Router.route(method: .POST, path: "/diagnostics/distributed") == .notFound)
    }

    @Test("GET /diagnostics/runtime routes to v1DiagnosticsRuntime")
    func routeDiagnosticsRuntime() {
        #expect(Router.route(method: .GET, path: "/diagnostics/runtime") == .v1DiagnosticsRuntime)
        #expect(Router.normalize("/v1/diagnostics/runtime") == "/diagnostics/runtime")
        #expect(Router.route(method: .POST, path: "/diagnostics/runtime") == .notFound)
    }

    @Test("GET diagnostics models memory and benchmarks routes")
    func routeAdditionalDiagnostics() {
        #expect(Router.route(method: .GET, path: "/diagnostics/models") == .v1DiagnosticsModels)
        #expect(Router.route(method: .GET, path: "/diagnostics/memory") == .v1DiagnosticsMemory)
        #expect(Router.route(method: .GET, path: "/diagnostics/benchmarks") == .v1DiagnosticsBenchmarks)
        #expect(Router.normalize("/v1/diagnostics/models") == "/diagnostics/models")
        #expect(Router.route(method: .POST, path: "/diagnostics/benchmarks") == .notFound)
    }

    @Test("GET /mcp/sse routes to v1MCPSse")
    func routeMCPSse() {
        #expect(Router.route(method: .GET, path: "/mcp/sse") == .v1MCPSse)
        #expect(Router.route(method: .POST, path: "/mcp/sse") == .notFound)
    }

    @Test("POST GET and DELETE /mcp/messages route to v1MCPMessage")
    func routeMCPMessage() {
        #expect(Router.route(method: .POST, path: "/mcp/messages") == .v1MCPMessage)
        #expect(Router.route(method: .GET, path: "/mcp/messages") == .v1MCPMessage)
        #expect(Router.route(method: .DELETE, path: "/mcp/messages") == .v1MCPMessage)
    }

    @Test("GET /mcp/tools/search routes to v1MCPToolsSearch")
    func routeMCPToolsSearch() {
        #expect(Router.route(method: .GET, path: "/mcp/tools/search") == .v1MCPToolsSearch)
        #expect(Router.normalize("/v1/mcp/tools/search?q=reminders&limit=5") == "/mcp/tools/search")
        #expect(Router.route(method: .POST, path: "/mcp/tools/search") == .notFound)
    }

    @Test("extractSegment decodes percent-encoded names")
    func extractSegmentPercentEncoded() {
        #expect(Router
            .extractSegment("/mcp/servers/Apple%20Notes/health", under: "/mcp/servers/", suffix: "/health") ==
            "Apple Notes")
        #expect(Router.extractSegment("/mcp/servers/My%20Server", under: "/mcp/servers/") == "My Server")
        #expect(Router
            .extractSegment("/providers/Some%20Provider/health", under: "/providers/", suffix: "/health") ==
            "Some Provider")
        #expect(Router
            .extractSegment("/providers/Command%20Code/models", under: "/providers/", suffix: "/models") ==
            "Command Code")
    }

    @Test("extractSegment still works with plain (non-encoded) names")
    func extractSegmentPlainNames() {
        #expect(Router
            .extractSegment("/mcp/servers/myserver/health", under: "/mcp/servers/", suffix: "/health") == "myserver")
        #expect(Router.extractSegment("/providers/openai/health", under: "/providers/", suffix: "/health") == "openai")
        #expect(Router.extractSegment("/mcp/servers/myserver", under: "/mcp/servers/") == "myserver")
    }
}
