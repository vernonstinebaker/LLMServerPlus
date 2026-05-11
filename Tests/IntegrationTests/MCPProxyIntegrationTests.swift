import Foundation
import Inference
import LLMServerModels
import MCP
import ServerCore
import Testing

// MARK: - MCP HTTP Proxy End-to-End Tests

struct MCPProxyIntegrationTests {
    private func makeServerStopTask(_ server: LLMServer) -> Task<Void, Never> {
        Task {
            try? await server.stop()
        }
    }

    // MARK: - Helpers

    private func makeServer(
        mcpEnabled: Bool = true,
        authToken: String? = nil,
        trustLoopback: Bool = true,
        mcpService: (any MCPService)? = nil
    ) async throws -> (LLMServer, Int) {
        let config = ServerConfig(
            port: 0,
            authToken: authToken,
            trustLoopback: trustLoopback,
            mcpEnabled: mcpEnabled
        )
        let svc = mcpService ?? StubProxyMCPService()
        let server = LLMServer(config: config, modelService: ProxyTestModelService(), mcpService: svc)
        let port = try await server.start()
        return (server, port)
    }

    private func mcpPost(
        port: Int,
        path: String,
        body: [String: Any],
        sessionID: String? = nil,
        authorization: String? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)\(path)")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Stateless transport requires only application/json
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        if let sid = sessionID {
            request.setValue(sid, forHTTPHeaderField: "MCP-Session-Id")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: request)
        return try (data, #require(resp as? HTTPURLResponse))
    }

    private func mcpGet(
        port: Int,
        path: String,
        accept: String = "text/event-stream",
        authorization: String? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)\(path)")))
        request.httpMethod = "GET"
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        let (data, resp) = try await URLSession.shared.data(for: request)
        return try (data, #require(resp as? HTTPURLResponse))
    }

    // MARK: - Tests

    @Test("POST /mcp/messages initialize returns 200 with MCP result")
    func proxyInitializeReturns200() async throws {
        let svc = StubProxyMCPService()
        try await svc.startProxyServer()
        let (server, port) = try await makeServer(mcpService: svc)
        defer { _ = makeServerStopTask(server) }

        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "1",
            "method": "initialize",
            "params": [
                "protocolVersion": "2024-11-05",
                "capabilities": [:] as [String: Any],
                "clientInfo": ["name": "test", "version": "1.0"]
            ] as [String: Any]
        ]
        let (data, response) = try await mcpPost(port: port, path: "/mcp/messages", body: body)
        #expect(response.statusCode == 200)

        let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let result = parsed?["result"] as? [String: Any]
        let serverInfo = result?["serverInfo"] as? [String: Any]
        #expect(serverInfo?["name"] as? String == "LLMServerPlus MCP Proxy")
        #expect(result?["protocolVersion"] as? String == "2024-11-05")
    }

    @Test("POST /mcp/messages tools/list returns registered tools")
    func proxyToolsListReturnsTools() async throws {
        let svc = try await StubProxyMCPService.withEchoTool()
        try await svc.startProxyServer()
        let (server, port) = try await makeServer(mcpService: svc)
        defer { _ = makeServerStopTask(server) }

        // Step 1: initialize
        let initBody: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "1",
            "method": "initialize",
            "params": [
                "protocolVersion": "2024-11-05",
                "capabilities": [:] as [String: Any],
                "clientInfo": ["name": "test", "version": "1.0"]
            ] as [String: Any]
        ]
        let (_, initResponse) = try await mcpPost(port: port, path: "/mcp/messages", body: initBody)
        #expect(initResponse.statusCode == 200)

        // Step 2: tools/list (stateless: no session ID or initialized notification needed)
        let listBody: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "2",
            "method": "tools/list",
            "params": [:] as [String: Any]
        ]
        let (listData, listResponse) = try await mcpPost(port: port, path: "/mcp/messages", body: listBody)
        #expect(listResponse.statusCode == 200)

        let parsed = try JSONSerialization.jsonObject(with: listData) as? [String: Any]
        let result = parsed?["result"] as? [String: Any]
        let tools = result?["tools"] as? [[String: Any]]
        #expect(tools?.contains { $0["name"] as? String == "echo_stub" } == true)
    }

    @Test("POST /mcp/messages tools/call returns proxied tool result")
    func proxyToolsCallReturnsToolResult() async throws {
        let svc = try await StubProxyMCPService.withEchoTool()
        try await svc.startProxyServer()
        let (server, port) = try await makeServer(mcpService: svc)
        defer { _ = makeServerStopTask(server) }

        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "3",
            "method": "tools/call",
            "params": [
                "name": "echo_stub",
                "arguments": ["text": "hello"] as [String: Any]
            ] as [String: Any]
        ]

        let (data, response) = try await mcpPost(port: port, path: "/mcp/messages", body: body)
        #expect(response.statusCode == 200)

        let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let result = parsed?["result"] as? [String: Any]
        let content = result?["content"] as? [[String: Any]]
        #expect(content?.first?["type"] as? String == "text")
        #expect(content?.first?["text"] as? String == "echo: hello")
        #expect(result?["isError"] == nil)
    }

    @Test("GET /mcp/sse returns 405 for stateless MCP hub transport")
    func proxySSEIsExplicitlyUnsupported() async throws {
        let svc = StubProxyMCPService()
        try await svc.startProxyServer()
        let (server, port) = try await makeServer(mcpService: svc)
        defer { _ = makeServerStopTask(server) }

        let (data, response) = try await mcpGet(port: port, path: "/mcp/sse")
        #expect(response.statusCode == 405)
        #expect(response.value(forHTTPHeaderField: "Allow") == "POST")

        let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let error = parsed?["error"] as? [String: Any]
        #expect(error?["message"] as? String == "Invalid Request: Method Not Allowed")
    }

    @Test("MCP proxy endpoints require bearer auth when configured")
    func proxyEndpointsRequireAuth() async throws {
        let svc = try await StubProxyMCPService.withEchoTool()
        try await svc.startProxyServer()
        let (server, port) = try await makeServer(
            authToken: "secret",
            trustLoopback: false,
            mcpService: svc
        )
        defer { _ = makeServerStopTask(server) }

        let initBody: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "1",
            "method": "initialize",
            "params": [
                "protocolVersion": "2024-11-05",
                "capabilities": [:] as [String: Any],
                "clientInfo": ["name": "test", "version": "1.0"]
            ] as [String: Any]
        ]

        let (_, unauthorizedPost) = try await mcpPost(port: port, path: "/mcp/messages", body: initBody)
        #expect(unauthorizedPost.statusCode == 401)

        let (_, authorizedPost) = try await mcpPost(
            port: port,
            path: "/mcp/messages",
            body: initBody,
            authorization: "Bearer secret"
        )
        #expect(authorizedPost.statusCode == 200)

        let (_, unauthorizedGet) = try await mcpGet(port: port, path: "/mcp/sse")
        #expect(unauthorizedGet.statusCode == 401)

        let (_, authorizedGet) = try await mcpGet(
            port: port,
            path: "/mcp/sse",
            authorization: "Bearer secret"
        )
        #expect(authorizedGet.statusCode == 405)
    }

    @Test("MCP proxy returns 404 when MCP is disabled")
    func proxyReturns404WhenDisabled() async throws {
        let config = ServerConfig(port: 0, mcpEnabled: false)
        let server = LLMServer(config: config, modelService: ProxyTestModelService())
        let port = try await server.start()
        defer { _ = makeServerStopTask(server) }

        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "1",
            "method": "initialize",
            "params": [
                "protocolVersion": "2024-11-05",
                "capabilities": [:] as [String: Any],
                "clientInfo": ["name": "test", "version": "1.0"]
            ] as [String: Any]
        ]
        let (_, response) = try await mcpPost(port: port, path: "/mcp/messages", body: body)
        #expect(response.statusCode == 404)
    }

    @Test("LLMServer stop cleans up proxy transport")
    func serverStopCleansUpProxy() async throws {
        let svc = StubProxyMCPService()
        try await svc.startProxyServer()
        let (server, _) = try await makeServer(mcpService: svc)

        try await server.stop()

        let result = await svc.handleProxyRequest(method: "POST", path: "/mcp/messages", headers: [:], body: nil)
        #expect(result == nil)
    }
}

// MARK: - Test Support Types

private final actor StubProxyMCPService: MCPService {
    private var proxyTransport: StatelessHTTPServerTransport?
    private var proxyServer: Server?
    private var proxyTask: Task<Void, Never>?
    private var hasEchoTool = false

    static func withEchoTool() async throws -> StubProxyMCPService {
        let svc = StubProxyMCPService()
        await svc.injectEchoTool()
        return svc
    }

    func injectEchoTool() {
        hasEchoTool = true
    }

    func startProxyServer() async throws {
        guard proxyServer == nil else { return }
        let transport = StatelessHTTPServerTransport()
        let server = Server(
            name: "LLMServerPlus MCP Proxy",
            version: "0.1.0",
            capabilities: .init(tools: .init(listChanged: true))
        )
        let capturedHasEcho = hasEchoTool
        await server.withMethodHandler(ListTools.self) { _ in
            if capturedHasEcho {
                return .init(tools: [
                    Tool(
                        name: "echo_stub",
                        description: "Echoes input",
                        inputSchema: .object(["type": .string("object")])
                    )
                ])
            }
            return .init(tools: [])
        }
        await server.withMethodHandler(CallTool.self) { params in
            guard capturedHasEcho, params.name == "echo_stub" else {
                return .init(
                    content: [.text(text: "Unknown tool", annotations: nil, _meta: nil)],
                    isError: true
                )
            }

            let text = params.arguments?["text"]?.stringValue ?? ""
            return .init(content: [.text(text: "echo: \(text)", annotations: nil, _meta: nil)])
        }
        proxyTask = Task.detached(priority: .userInitiated) {
            try? await server.start(transport: transport)
            await server.waitUntilCompleted()
        }
        proxyServer = server
        proxyTransport = transport
    }

    func stopProxyServer() async {
        proxyTask?.cancel()
        proxyTask = nil
        if let s = proxyServer { await s.stop() }
        proxyServer = nil
        proxyTransport = nil
    }

    func handleProxyRequest(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?
    ) async -> HTTPResponse? {
        guard let transport = proxyTransport else { return nil }
        let request = HTTPRequest(method: method, headers: headers, body: body, path: path)
        return await transport.handleRequest(request)
    }

    func refreshServers(_: [MCPServerConfig]) async {}
    func status() async throws -> MCPStatusResponse {
        MCPStatusResponse(servers: [])
    }

    func listTools() async throws -> MCPToolsResponse {
        MCPToolsResponse(servers: [], tools: [])
    }

    func listToolsForServer(_: String) async throws -> MCPServerSummary {
        throw MCPServiceError.invalidConfiguration("stub")
    }

    func callTool(name _: String, arguments _: JSONValue?) async throws -> MCPCallResponse {
        MCPCallResponse(content: [], isError: false)
    }
}

private struct ProxyTestModelService: ModelService {
    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "proxy-test",
            created: 0,
            model: request.model,
            choices: [.init(index: 0, message: .init(role: "assistant", content: .text("ok")), finishReason: "stop")]
        )
    }

    func streamChat(request _: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        AsyncThrowingStream { $0.finish() }
    }
}
