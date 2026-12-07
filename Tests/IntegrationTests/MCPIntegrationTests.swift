import Foundation
import Inference
import LLMServerModels
import MCP
import ServerCore
import Testing

struct MCPIntegrationTests {
    private func makeServerStopTask(_ server: LLMServer) -> Task<Void, Never> {
        Task {
            try? await server.stop()
        }
    }

    private func makeServer(config: ServerConfig, mcpService: any MCPService) -> LLMServer {
        LLMServer(
            config: config,
            modelService: MCPIntegrationModelService(),
            mcpService: mcpService,
            persist: { _ in }
        )
    }

    private var realMCPTestsEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_REAL_MCP_TESTS"] == "1"
    }

    private var webDAVCommand: String {
        let value = ProcessInfo.processInfo.environment["LLMSERVERPLUS_MCP_WEBDAV_COMMAND"] ?? "~/bin/webdav-mcp"
        return (value as NSString).expandingTildeInPath
    }

    private var vikunjaCommand: String {
        let value = ProcessInfo.processInfo.environment["LLMSERVERPLUS_MCP_VIKUNJA_COMMAND"] ?? "~/bin/vikunja-mcp"
        return (value as NSString).expandingTildeInPath
    }

    private var playwrightURL: String {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_MCP_PLAYWRIGHT_URL"] ?? "http://localhost:8931/mcp"
    }

    @Test("http mcp endpoints list and call tools")
    func httpMCPEndpoints() async throws {
        let config = ServerConfig(port: 0, mcpEnabled: true)
        let mcpService = StubHTTPMCPService()
        let server = makeServer(config: config, mcpService: mcpService)

        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let toolsURL = try #require(URL(string: "http://127.0.0.1:\(port)/mcp/tools"))
        let (toolsData, toolsResponse) = try await URLSession.shared.data(from: toolsURL)
        let toolsHTTP = try #require(toolsResponse as? HTTPURLResponse)
        #expect(toolsHTTP.statusCode == 200)
        let tools = try JSONCoding.decode(MCPToolsResponse.self, from: toolsData)
        #expect(tools.tools.contains { $0.name == "demo_echo" })
        #expect(tools.tools.first?.title == "Echo Tool")
        #expect(tools.tools.first?.annotations?.readOnlyHint == true)

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/mcp/call")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(MCPCallRequest(
            name: "demo_echo",
            arguments: .object(["text": .string("hello")])
        ))
        let (callData, callResponse) = try await URLSession.shared.data(for: request)
        let callHTTP = try #require(callResponse as? HTTPURLResponse)
        #expect(callHTTP.statusCode == 200)
        let result = try JSONCoding.decode(MCPCallResponse.self, from: callData)
        #expect(result.content.first?.text == "hello")
    }

    @Test("mcp tools search returns ranked results")
    func mcpToolsSearchReturnsRankedResults() async throws {
        let config = ServerConfig(port: 0, mcpEnabled: true)
        let mcpService = StubHTTPMCPService()
        let server = makeServer(config: config, mcpService: mcpService)

        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        components.path = "/mcp/tools/search"
        components.queryItems = [
            URLQueryItem(name: "q", value: "echo demo"),
            URLQueryItem(name: "limit", value: "1")
        ]

        let url = try #require(components.url)
        let (data, response) = try await URLSession.shared.data(from: url)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 200)

        let payload = try JSONCoding.decode(MCPToolSearchResponse.self, from: data)
        #expect(payload.query == "echo demo")
        #expect(payload.results.count == 1)
        #expect(payload.results.first?.tool.name == "demo_echo")
    }

    @Test("mcp tools search supports server filter")
    func mcpToolsSearchSupportsServerFilter() async throws {
        let config = ServerConfig(port: 0, mcpEnabled: true)
        let mcpService = StubHTTPMCPService()
        let server = makeServer(config: config, mcpService: mcpService)

        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        components.path = "/mcp/tools/search"
        components.queryItems = [
            URLQueryItem(name: "q", value: "list"),
            URLQueryItem(name: "server", value: "webdav")
        ]

        let url = try #require(components.url)
        let (data, response) = try await URLSession.shared.data(from: url)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 200)

        let payload = try JSONCoding.decode(MCPToolSearchResponse.self, from: data)
        #expect(payload.results.map(\.tool.name) == ["webdav_list_files"])
    }

    @Test("real remote playwright mcp is reachable when enabled")
    func remotePlaywrightReachable() async throws {
        guard realMCPTestsEnabled else {
            return
        }

        let manager = MCPServiceManager(configuredServers: [
            MCPServerConfig(
                name: "playwright",
                transport: .streamableHTTP,
                url: playwrightURL,
                autoConnect: true
            )
        ])
        defer {
            Task {
                await manager.stopProxyServer()
            }
        }

        let tools = try await manager.listTools()
        #expect(tools.servers.first?.connected == true)
        #expect(!tools.tools.isEmpty)
    }

    @Test("real stdio vikunja mcp can call current user tool when enabled")
    func realVikunjaToolCall() async throws {
        guard realMCPTestsEnabled else {
            return
        }

        let url = try requireEnvironment("LLMSERVERPLUS_MCP_VIKUNJA_URL")
        let token = try requireEnvironment("LLMSERVERPLUS_MCP_VIKUNJA_TOKEN")

        let manager = MCPServiceManager(configuredServers: [
            MCPServerConfig(
                name: "vikunja",
                transport: .stdio,
                command: vikunjaCommand,
                environment: [
                    "VIKUNJA_URL": url,
                    "VIKUNJA_TOKEN": token
                ],
                autoConnect: true
            )
        ])
        defer {
            Task {
                await manager.stopProxyServer()
            }
        }

        let tools = try await manager.listTools()
        #expect(tools.servers.first?.connected == true)
        #expect(tools.tools.contains { $0.name == "vikunja_get_current_user" })

        let response = try await manager.callTool(name: "vikunja_get_current_user", arguments: .object([:]))
        let combinedText = response.content.compactMap(\.text).joined(separator: "\n")
        #expect(!combinedText.isEmpty)
        #expect(combinedText.localizedCaseInsensitiveContains("username") || combinedText
            .localizedCaseInsensitiveContains("name"))
    }

    @Test("real stdio webdav mcp lists tools when enabled")
    func realWebDAVToolsList() async throws {
        guard realMCPTestsEnabled else {
            return
        }

        let url = try requireEnvironment("LLMSERVERPLUS_MCP_WEBDAV_URL")
        let username = try requireEnvironment("LLMSERVERPLUS_MCP_WEBDAV_USERNAME")
        let password = try requireEnvironment("LLMSERVERPLUS_MCP_WEBDAV_PASSWORD")

        let manager = MCPServiceManager(configuredServers: [
            MCPServerConfig(
                name: "webdav",
                transport: .stdio,
                command: webDAVCommand,
                environment: [
                    "WEBDAV_URL": url,
                    "WEBDAV_USERNAME": username,
                    "WEBDAV_PASSWORD": password
                ],
                autoConnect: true
            )
        ])
        defer {
            Task {
                await manager.stopProxyServer()
            }
        }

        let tools = try await manager.listTools()
        #expect(tools.servers.first?.connected == true)
        #expect(!tools.tools.isEmpty)
        #expect(tools.tools.contains { $0.name.contains("stat") || $0.name.contains("list") })
    }

    private func requireEnvironment(_ key: String) throws -> String {
        guard let value = ProcessInfo.processInfo.environment[key], !value.isEmpty else {
            throw RealMCPEnvironmentError.missing(key)
        }
        return value
    }
}

private enum RealMCPEnvironmentError: Error, LocalizedError {
    case missing(String)

    var errorDescription: String? {
        switch self {
        case let .missing(key):
            "Missing environment variable: \(key)"
        }
    }
}

private struct MCPIntegrationModelService: ModelService {
    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "mcp-integration-response",
            created: 0,
            model: request.model,
            choices: [.init(index: 0, message: .init(role: "assistant", content: .text("ok")), finishReason: "stop")]
        )
    }

    func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in continuation.finish() }
    }
}

private actor StubHTTPMCPService: MCPService {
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

    func refreshServers(_ servers: [MCPServerConfig]) async {}
    func status() async throws -> MCPStatusResponse {
        MCPStatusResponse(servers: [.init(id: UUID(), name: "demo", connected: true, toolCount: 1)])
    }

    func serverStatus(name: String) async -> MCPServerSummary? {
        MCPServerSummary(id: UUID(), name: name, connected: true, toolCount: 1)
    }

    func listTools() async throws -> MCPToolsResponse {
        MCPToolsResponse(
            servers: [
                .init(id: UUID(), name: "demo", connected: true, toolCount: 1),
                .init(id: UUID(), name: "webdav", connected: true, toolCount: 1)
            ],
            tools: [
                .init(
                    name: "demo_echo",
                    title: "Echo Tool",
                    description: "Echo text back to the caller",
                    inputSchema: .object(["type": .string("object")]),
                    annotations: .init(readOnlyHint: true),
                    meta: .object(["vendor.example/source": .string("stub")])
                ),
                .init(
                    name: "webdav_list_files",
                    title: "List Files",
                    description: "List files in a remote directory",
                    inputSchema: .object(["type": .string("object")]),
                    annotations: .init(readOnlyHint: true),
                    meta: .object(["vendor.example/source": .string("stub")])
                )
            ]
        )
    }

    func listToolsForServer(_ name: String) async throws -> MCPServerSummary {
        MCPServerSummary(
            id: UUID(),
            name: name,
            connected: true,
            toolCount: 1,
            tools: [.init(
                name: "demo_echo",
                title: "Echo Tool",
                description: "Echo",
                inputSchema: .object(["type": .string("object")]),
                annotations: .init(readOnlyHint: true),
                meta: .object(["vendor.example/source": .string("stub")])
            )]
        )
    }

    func searchTools(query: String, limit: Int, server: String?) async throws -> MCPToolSearchResponse {
        let response = try await listTools()
        let index = MCPToolSearchIndex(tools: response.tools.map { tool in
            let serverName = tool.name.hasPrefix("webdav_") ? "webdav" : "demo"
            return MCPToolSearchDocument(tool: tool, serverName: serverName)
        })
        return MCPToolSearchResponse(query: query, results: index.search(query: query, limit: limit, server: server))
    }

    func callTool(name: String, arguments: JSONValue?) async throws -> MCPCallResponse {
        let text: String = if case let .object(object) = arguments, case let .string(value)? = object["text"] {
            value
        } else {
            ""
        }
        return MCPCallResponse(content: [.init(type: "text", text: text)], isError: false)
    }
}
