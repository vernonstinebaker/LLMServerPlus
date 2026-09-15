import Foundation
import Inference
import LLMServerModels
import MCP
@testable import ServerCore
import Testing

struct MCPServersHandlerTests {
    @Test("GET mcp/servers returns empty array when no servers configured")
    func getServersEmpty() async {
        let config = ServerConfig(mcpServers: [])
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            mcpService: nil as (any MCPService)?
        )
        let (status, body) = await handler.handleGet()
        #expect(status.code == 200)
        #expect(body == "[]")
    }

    @Test("GET mcp/servers returns configured servers")
    func getServersReturnsList() async {
        let server = MCPServerConfig(name: "webdav", transport: .streamableHTTP, url: "http://localhost:9000")
        let config = ServerConfig(mcpServers: [server])
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            mcpService: nil as (any MCPService)?
        )
        let (status, body) = await handler.handleGet()
        #expect(status.code == 200)
        #expect(body.contains("webdav"))
    }

    @Test("POST mcp/servers upserts new server and returns 200")
    func upsertNewServer() async throws {
        let config = ServerConfig(mcpServers: [])
        let spy = ConfigSpy()
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { new in await spy.record(new)
                return new
            },
            mcpService: nil as (any MCPService)?
        )
        let serverConfig = MCPServerConfig(name: "webdav", transport: .streamableHTTP, url: "http://localhost:9000")
        let body = try JSONCoding.encode(serverConfig)
        let (status, _) = await handler.handleUpsert(body: body)
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.mcpServers.count == 1)
        #expect(received?.mcpServers.first?.name == "webdav")
        #expect(received?.mcpEnabled == true)
    }

    @Test("POST mcp/servers sets mcpEnabled true even when config started with mcpEnabled false")
    func upsertEnablesMCPWhenDisabled() async throws {
        let config = ServerConfig(mcpEnabled: false, mcpServers: [])
        let spy = ConfigSpy()
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { new in await spy.record(new)
                return new
            },
            mcpService: nil as (any MCPService)?
        )
        let serverConfig = MCPServerConfig(name: "webdav", transport: .streamableHTTP, url: "http://localhost:9000")
        let body = try JSONCoding.encode(serverConfig)
        let (status, _) = await handler.handleUpsert(body: body)
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.mcpEnabled == true)
    }

    @Test("POST mcp/servers replaces server with same name preserving other servers")
    func upsertReplacesExistingByName() async throws {
        let existing = MCPServerConfig(name: "webdav", transport: .streamableHTTP, url: "http://old:9000")
        let other = MCPServerConfig(name: "other", transport: .streamableHTTP, url: "http://other:9001")
        let config = ServerConfig(mcpServers: [existing, other])
        let spy = ConfigSpy()
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { new in await spy.record(new)
                return new
            },
            mcpService: nil as (any MCPService)?
        )
        let updated = MCPServerConfig(name: "webdav", transport: .streamableHTTP, url: "http://new:9000")
        let body = try JSONCoding.encode(updated)
        let (status, _) = await handler.handleUpsert(body: body)
        #expect(status.code == 200)
        let received = await spy.received
        #expect(received?.mcpServers.count == 2)
        let webdav = received?.mcpServers.first { $0.name == "webdav" }
        #expect(webdav?.url == "http://new:9000")
    }

    @Test("POST mcp/servers with nil body returns 400")
    func upsertNilBodyReturns400() async {
        let config = ServerConfig()
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            mcpService: nil as (any MCPService)?
        )
        let (status, _) = await handler.handleUpsert(body: nil)
        #expect(status.code == 400)
    }

    @Test("DELETE mcp/servers/:name removes server and returns 204")
    func deleteServerReturns204() async {
        let server = MCPServerConfig(name: "webdav", transport: .streamableHTTP, url: "http://localhost:9000")
        let config = ServerConfig(mcpServers: [server])
        let spy = ConfigSpy()
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { new in await spy.record(new)
                return new
            },
            mcpService: nil as (any MCPService)?
        )
        let (status, _) = await handler.handleDelete(name: "webdav")
        #expect(status.code == 204)
        let received = await spy.received
        #expect(received?.mcpServers.isEmpty == true)
    }

    @Test("DELETE nonexistent mcp server returns 404")
    func deleteNonexistentReturns404() async {
        let config = ServerConfig(mcpServers: [])
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            mcpService: nil as (any MCPService)?
        )
        let (status, _) = await handler.handleDelete(name: "ghost")
        #expect(status.code == 404)
    }

    @Test("GET mcp/servers/:name/health returns 404 when no mcpService")
    func serverHealthWithoutServiceReturns404() async {
        let server = MCPServerConfig(name: "webdav", transport: .streamableHTTP, url: "http://localhost:9000")
        let config = ServerConfig(mcpServers: [server])
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            mcpService: nil as (any MCPService)?
        )
        let (status, _) = await handler.handleServerHealth(name: "webdav")
        #expect(status.code == 404)
    }

    @Test("GET mcp/servers/:name/health observes a live MCP service replacement")
    func serverHealthObservesLiveMCPService() async {
        let server = MCPServerConfig(name: "webdav", transport: .streamableHTTP, url: "http://localhost:9000")
        let config = ServerConfig(mcpServers: [server])
        let box = MCPServiceBox(StubMCPService())
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            mcpService: nil as (any MCPService)?,
            mcpServiceProvider: { box.service }
        )
        let enabled = await handler.handleServerHealth(name: "webdav")
        #expect(enabled.0.code == 200)
        box.update(nil)
        let disabled = await handler.handleServerHealth(name: "webdav")
        #expect(disabled.0.code == 404)
    }

    @Test("GET mcp/servers/ghost/health returns 404 for unknown name")
    func serverHealthUnknownNameReturns404() async {
        let config = ServerConfig(mcpServers: [])
        let stub: any MCPService = StubMCPService()
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            mcpService: stub
        )
        let (status, _) = await handler.handleServerHealth(name: "ghost")
        #expect(status.code == 404)
    }

    @Test("GET mcp/servers/webdav/health returns status when server is configured")
    func serverHealthKnownNameReturnsStatus() async {
        let server = MCPServerConfig(name: "webdav", transport: .streamableHTTP, url: "http://localhost:9000")
        let config = ServerConfig(mcpServers: [server])
        let stub: any MCPService = StubMCPService()
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            mcpService: stub
        )
        let (status, body) = await handler.handleServerHealth(name: "webdav")
        #expect(status.code == 200)
        #expect(body.contains("webdav"))
    }

    @Test("GET mcp/servers/webdav/health response omits tool schemas")
    func serverHealthOmitsToolSchemas() async throws {
        let server = MCPServerConfig(name: "webdav", transport: .streamableHTTP, url: "http://localhost:9000")
        let config = ServerConfig(mcpServers: [server])
        let stub: any MCPService = StubMCPService()
        let handler = MCPServersHandler(
            currentConfig: { config },
            mutate: { _ in config },
            mcpService: stub
        )
        let (status, body) = await handler.handleServerHealth(name: "webdav")
        #expect(status.code == 200)
        let data = try #require(body.data(using: .utf8))
        let summary = try JSONCoding.decode(MCPServerSummary.self, from: data)
        #expect(summary.toolCount == 1)
        #expect(summary.tools == nil)
    }
}

private actor ConfigSpy {
    private(set) var received: ServerConfig?
    func record(_ config: ServerConfig) {
        received = config
    }
}

private actor StubMCPService: MCPService {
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
        MCPStatusResponse(servers: [
            MCPServerSummary(id: UUID(), name: "webdav", connected: true, toolCount: 1)
        ])
    }

    func serverStatus(name: String) async -> MCPServerSummary? {
        MCPServerSummary(id: UUID(), name: name, connected: true, toolCount: 1)
    }

    func listTools() async throws -> MCPToolsResponse {
        MCPToolsResponse(
            servers: [
                MCPServerSummary(
                    id: UUID(),
                    name: "webdav",
                    connected: true,
                    toolCount: 1,
                    tools: [MCPToolDescriptor(
                        name: "webdav_list_files",
                        title: "List Files",
                        description: "List files",
                        inputSchema: .object([:]),
                        annotations: .init(readOnlyHint: true)
                    )]
                )
            ],
            tools: [MCPToolDescriptor(
                name: "webdav_list_files",
                title: "List Files",
                description: "List files",
                inputSchema: .object([:]),
                annotations: .init(readOnlyHint: true)
            )]
        )
    }

    func listToolsForServer(_ name: String) async throws -> MCPServerSummary {
        MCPServerSummary(
            id: UUID(),
            name: name,
            connected: true,
            toolCount: 1,
            tools: [MCPToolDescriptor(
                name: "webdav_list_files",
                title: "List Files",
                description: "List files",
                inputSchema: .object([:]),
                annotations: .init(readOnlyHint: true)
            )]
        )
    }

    func searchTools(query: String, limit: Int, server: String?) async throws -> MCPToolSearchResponse {
        MCPToolSearchResponse(query: query, results: [])
    }

    func callTool(name: String, arguments: JSONValue?) async throws -> MCPCallResponse {
        throw MCPServiceError.serverNotConnected("stub")
    }
}
