import Foundation
import LLMServerCLI
import NIOHTTP1
@testable import ServerCore
import Testing

struct APIManifestTests {
    @Test("API.md documents every public HTTP route")
    func apiMarkdownDocumentsHTTPRoutes() throws {
        let markdown = try apiMarkdown()
        let missing = Self.httpNeedles.filter { !markdown.contains($0) }
        #expect(missing.isEmpty, "API.md is missing HTTP routes: \(missing.joined(separator: ", "))")
    }

    @Test("API.md documents CLI commands and serve queue flags")
    func apiMarkdownDocumentsCLICommands() throws {
        let markdown = try apiMarkdown()
        let missing = Self.cliNeedles.filter { !markdown.contains($0) }
        #expect(missing.isEmpty, "API.md is missing CLI surface: \(missing.joined(separator: ", "))")
    }

    @Test("CLI help lists mcp-bridge and serve queue flags")
    func cliHelpListsBridgeAndQueueFlags() {
        #expect(CLI.helpText.contains("mcp-bridge"))
        #expect(CLI.helpText.contains("--max-concurrent-slots"))
        #expect(CLI.helpText.contains("--max-queue-depth"))
    }

    @Test("router maps the documented HTTP surface")
    func routerMapsDocumentedHTTPSurface() {
        let samples: [(HTTPMethod, String, Router.Route)] = [
            (.GET, "/health", .system(.health)),
            (.HEAD, "/health", .system(.head)),
            (.GET, "/metrics", .system(.metrics)),
            (.GET, "/models", .models(.list)),
            (.POST, "/embeddings", .chat(.embeddings)),
            (.POST, "/chat/completions", .chat(.openAIChat)),
            (.POST, "/messages", .chat(.anthropicMessages)),
            (.GET, "/queue/status", .system(.queueStatus)),
            (.GET, "/diagnostics/distributed", .diagnostics(.distributed)),
            (.POST, "/shutdown", .system(.shutdown)),
            (.POST, "/reload", .system(.reload)),
            (.GET, "/log", .system(.log)),
            (.GET, "/log/inference", .system(.inferenceLog)),
            (.POST, "/mcp", .mcp(.message)),
            (.GET, "/settings", .settings(.get)),
            (.PUT, "/settings", .settings(.put)),
            (.PATCH, "/settings", .settings(.patch))
        ]
        for sample in samples {
            #expect(
                Router.route(method: sample.0, path: sample.1) == sample.2,
                "\(sample.0) \(sample.1)"
            )
        }
    }

    @Test("API.md labels distributed inference as evaluation-only")
    func apiMarkdownLabelsEvaluationOnlySurfaces() throws {
        let markdown = try apiMarkdown()
        let lowered = markdown.lowercased()
        #expect(lowered.contains("evaluation-only"))
        #expect(markdown.contains("executionReady"))
        #expect(markdown.contains("foundation_models_eligible"))
        #expect(markdown.contains("core_ai_eligible"))
    }

    @Test("API.md documents embeddings, log paging, and reload")
    func apiMarkdownDocumentsEmbeddingsPagingAndReload() throws {
        let markdown = try apiMarkdown()
        #expect(markdown.contains("/embeddings"))
        #expect(markdown.contains("nextCursor") || markdown.contains("newest first"))
        #expect(markdown.contains("/reload"))
        #expect(markdown.contains("/v1/shutdown") || markdown.contains("`/shutdown`"))
    }
}

private func apiMarkdown() throws -> String {
    let root = try repositoryRoot()
    return try String(contentsOf: root.appendingPathComponent("API.md"), encoding: .utf8)
}

private func repositoryRoot(from filePath: String = #filePath) throws -> URL {
    var url = URL(fileURLWithPath: filePath)
    for _ in 0 ..< 10 {
        url.deleteLastPathComponent()
        let marker = url.appendingPathComponent("API.md")
        if FileManager.default.fileExists(atPath: marker.path) {
            return url
        }
    }
    throw APIManifestError.repositoryRootNotFound
}

private enum APIManifestError: Error {
    case repositoryRootNotFound
}

private extension APIManifestTests {
    static let httpNeedles = [
        "`/health`",
        "`/metrics`",
        "`/v1/models`",
        "`/v1/embeddings`",
        "`/v1/chat/completions`",
        "`/v1/messages`",
        ":generateContent",
        ":streamGenerateContent",
        "`/queue/status`",
        "`/v1/diagnostics/cache`",
        "`/v1/diagnostics/runtime`",
        "`/v1/diagnostics/distributed`",
        "`/v1/diagnostics/models`",
        "`/v1/diagnostics/memory`",
        "`/v1/diagnostics/benchmarks`",
        "`/providers`",
        "`/settings`",
        "`/mcp/health`",
        "`/mcp/status`",
        "`/mcp/tools`",
        "`/mcp/call`",
        "`/mcp`",
        "`/log`",
        "`/log/inference`",
        "`/shutdown`",
        "`/reload`"
    ]

    static let cliNeedles = [
        "`mcp-bridge`",
        "`--max-concurrent-slots",
        "`--max-queue-depth"
    ]
}
