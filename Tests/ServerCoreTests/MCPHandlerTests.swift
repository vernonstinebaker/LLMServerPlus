import Foundation
import Inference
import LLMServerModels
import MCP
@testable import ServerCore
import Testing

struct MCPHandlerTests {
    @Test("health returns ok")
    func healthReturnsOK() {
        let handler = MCPHandler(mcpService: StubMCPService())
        let result = handler.handleHealth()
        #expect(result.0.code == 200)
        #expect(result.1.contains(#""status":"ok""#))
    }

    @Test("list tools returns encoded response")
    func listToolsReturnsResponse() async {
        let handler = MCPHandler(mcpService: StubMCPService())
        let result = await handler.handleListTools()
        #expect(result.0.code == 200)
        #expect(result.1.contains("webdav_list"))
        #expect(result.1.contains("Read Files"))
        #expect(result.1.contains(#""readOnlyHint":true"#))
    }

    @Test("status returns encoded server summaries")
    func statusReturnsResponse() async {
        let handler = MCPHandler(mcpService: StubMCPService())
        let result = await handler.handleStatus()
        #expect(result.0.code == 200)
        #expect(result.1.contains("webdav"))
        #expect(!result.1.contains("webdav_list"))
    }

    @Test("call tool forwards arguments")
    func callToolForwardsArguments() async throws {
        let service = StubMCPService()
        let handler = MCPHandler(mcpService: service)
        let body = try JSONCoding.encode(MCPCallRequest(
            name: "webdav_list",
            arguments: .object(["path": .string("/")])
        ))
        let result = await handler.handleCallTool(body: body)
        #expect(result.0.code == 200)
        #expect(result.1.contains("ok"))
        let lastCall = await service.lastCall
        #expect(lastCall?.0 == "webdav_list")
    }

    @Test("search tools returns ranked filtered response")
    func searchToolsReturnsRankedFilteredResponse() async throws {
        let handler = MCPHandler(mcpService: StubMCPService())

        let result = await handler.handleSearchTools(queryItems: [
            URLQueryItem(name: "q", value: "read files"),
            URLQueryItem(name: "limit", value: "1"),
            URLQueryItem(name: "server", value: "webdav")
        ])

        #expect(result.0.code == 200)
        let data = try #require(result.1.data(using: .utf8))
        let payload = try JSONCoding.decode(MCPToolSearchResponse.self, from: data)
        #expect(payload.results.count == 1)
        #expect(payload.results.first?.tool.name == "webdav_list")
        #expect(payload.results.first?.score ?? 0 > 0)
    }

    @Test("search tools returns 400 when query is missing")
    func searchToolsReturns400WhenQueryMissing() async {
        let handler = MCPHandler(mcpService: StubMCPService())

        let result = await handler.handleSearchTools(queryItems: [])

        #expect(result.0.code == 400)
        #expect(result.1.contains("Missing search query"))
    }
}

private actor StubMCPService: MCPService {
    private(set) var lastCall: (String, JSONValue?)?

    func startProxyServer() async throws {}
    func stopProxyServer() async {}
    func handleProxyRequest(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?
    ) async -> HTTPResponse? {
        nil
    }

    func status() async throws -> MCPStatusResponse {
        MCPStatusResponse(servers: [.init(id: UUID(), name: "webdav", connected: true, toolCount: 1)])
    }

    func serverStatus(name: String) async -> MCPServerSummary? {
        MCPServerSummary(id: UUID(), name: name, connected: true, toolCount: 1)
    }

    func listTools() async throws -> MCPToolsResponse {
        MCPToolsResponse(
            servers: [.init(id: UUID(), name: "webdav", connected: true, toolCount: 1)],
            tools: [.init(
                name: "webdav_list",
                title: "Read Files",
                description: "List files",
                inputSchema: .object(["type": .string("object")]),
                annotations: .init(readOnlyHint: true),
                icons: [.init(src: "https://example.com/icon.png", mimeType: "image/png")],
                meta: .object(["vendor.example/source": .string("stub")])
            )]
        )
    }

    func listToolsForServer(_ name: String) async throws -> MCPServerSummary {
        MCPServerSummary(id: UUID(), name: name, connected: true, toolCount: 1)
    }

    func searchTools(query: String, limit: Int, server: String?) async throws -> MCPToolSearchResponse {
        let allTools = try await listTools()
        let filtered = allTools.tools.filter { tool in
            guard let server else { return true }
            return tool.name.hasPrefix(server + "_")
        }
        let results = filtered.prefix(limit).enumerated().map { index, tool in
            MCPToolSearchResult(tool: tool, serverName: "webdav", score: Double(limit - index))
        }
        return MCPToolSearchResponse(query: query, results: Array(results))
    }

    func callTool(name: String, arguments: JSONValue?) async throws -> MCPCallResponse {
        lastCall = (name, arguments)
        return MCPCallResponse(content: [.init(type: "text", text: "ok")], isError: false)
    }
}
