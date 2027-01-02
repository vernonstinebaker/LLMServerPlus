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
        #expect(Router.route(method: .GET, path: "/") == .system(.health))
        #expect(Router.route(method: .GET, path: "/health") == .system(.health))
        #expect(Router.route(method: .GET, path: "/models") == .models(.list))
        #expect(Router.route(method: .GET, path: "/mcp/status") == .mcp(.status))
        #expect(Router.route(method: .GET, path: "/mcp/tools") == .mcp(.tools))
        #expect(Router.route(method: .POST, path: "/embeddings") == .chat(.embeddings))
        #expect(Router.route(method: .POST, path: "/chat/completions") == .chat(.openAIChat))
        #expect(Router.route(method: .POST, path: "/messages") == .chat(.anthropicMessages))
        #expect(Router.route(method: .POST, path: "/mcp/call") == .mcp(.call))
        #expect(Router.route(method: .GET, path: "/log") == .system(.log))
        #expect(Router.route(method: .GET, path: "/log/inference") == .system(.inferenceLog))
    }

    @Test("HEAD only matches health endpoints")
    func headOnlyForHealth() {
        #expect(Router.route(method: .HEAD, path: "/") == .system(.head))
        #expect(Router.route(method: .HEAD, path: "/health") == .system(.head))
        #expect(Router.route(method: .HEAD, path: "/models") == .notFound)
        #expect(Router.route(method: .HEAD, path: "/chat/completions") == .notFound)
    }

    @Test("route matches Gemini generateContent with model name")
    func routeGeminiGenerateContent() {
        #expect(Router
            .route(method: .POST, path: "/models/gemini-pro:generateContent") ==
            .chat(.geminiGenerateContent(model: "gemini-pro")))
        #expect(Router
            .route(method: .POST, path: "/models/gemini-1.5-flash:generateContent") ==
            .chat(.geminiGenerateContent(model: "gemini-1.5-flash")))
    }

    @Test("route matches Gemini streamGenerateContent with model name")
    func routeGeminiStreamGenerateContent() {
        #expect(Router
            .route(method: .POST, path: "/models/gemini-pro:streamGenerateContent") ==
            .chat(.geminiStreamGenerateContent(model: "gemini-pro")))
        #expect(Router
            .route(method: .POST, path: "/models/gemini-2.0-flash:streamGenerateContent") ==
            .chat(.geminiStreamGenerateContent(model: "gemini-2.0-flash")))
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
        #expect(Router.route(method: .POST, path: path) == .chat(.geminiGenerateContent(model: "gemini-2.0-flash")))
    }

    @Test("event loop thread count is capped at 4")
    func eventLoopThreadCountCappedAt4() {
        #expect(LLMServer.eventLoopThreadCount() <= 4)
        #expect(LLMServer.eventLoopThreadCount() >= 1)
    }

    @Test("GET /queue/status routes to queueStatus")
    func routeQueueStatus() {
        #expect(Router.route(method: .GET, path: "/queue/status") == .system(.queueStatus))
    }

    @Test("GET /metrics and /v1/metrics route to system.metrics")
    func routeMetrics() {
        #expect(Router.route(method: .GET, path: "/metrics") == .system(.metrics))
        #expect(Router.normalize("/v1/metrics") == "/metrics")
        #expect(Router.route(method: .POST, path: "/metrics") == .notFound)
    }

    @Test("GET /diagnostics/cache routes to diagnostics.cache")
    func routeDiagnosticsCache() {
        #expect(Router.route(method: .GET, path: "/diagnostics/cache") == .diagnostics(.cache))
        #expect(Router.normalize("/v1/diagnostics/cache") == "/diagnostics/cache")
        #expect(Router.route(method: .POST, path: "/diagnostics/cache") == .notFound)
    }

    @Test("GET /diagnostics/distributed routes to diagnostics.distributed")
    func routeDiagnosticsDistributed() {
        #expect(Router.route(method: .GET, path: "/diagnostics/distributed") == .diagnostics(.distributed))
        #expect(Router.normalize("/v1/diagnostics/distributed") == "/diagnostics/distributed")
        #expect(Router.route(method: .POST, path: "/diagnostics/distributed") == .notFound)
    }

    @Test("GET /diagnostics/runtime routes to diagnostics.runtime")
    func routeDiagnosticsRuntime() {
        #expect(Router.route(method: .GET, path: "/diagnostics/runtime") == .diagnostics(.runtime))
        #expect(Router.normalize("/v1/diagnostics/runtime") == "/diagnostics/runtime")
        #expect(Router.route(method: .POST, path: "/diagnostics/runtime") == .notFound)
    }

    @Test("GET diagnostics models memory and benchmarks routes")
    func routeAdditionalDiagnostics() {
        #expect(Router.route(method: .GET, path: "/diagnostics/models") == .diagnostics(.models))
        #expect(Router.route(method: .GET, path: "/diagnostics/memory") == .diagnostics(.memory))
        #expect(Router.route(method: .GET, path: "/diagnostics/benchmarks") == .diagnostics(.benchmarks))
        #expect(Router.normalize("/v1/diagnostics/models") == "/diagnostics/models")
        #expect(Router.route(method: .POST, path: "/diagnostics/benchmarks") == .notFound)
    }

    @Test("POST GET and DELETE /mcp route to mcp.message")
    func routeMCPMessage() {
        #expect(Router.route(method: .POST, path: "/mcp") == .mcp(.message))
        #expect(Router.route(method: .GET, path: "/mcp") == .mcp(.message))
        #expect(Router.route(method: .DELETE, path: "/mcp") == .mcp(.message))
        #expect(Router.route(method: .POST, path: "/mcp/messages") == .notFound)
        #expect(Router.route(method: .GET, path: "/mcp/sse") == .notFound)
    }

    @Test("GET /mcp/tools/search routes to mcp.toolsSearch")
    func routeMCPToolsSearch() {
        #expect(Router.route(method: .GET, path: "/mcp/tools/search") == .mcp(.toolsSearch))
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
