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

    private func makeProxyStopTask(_ service: any MCPService) -> Task<Void, Never> {
        Task {
            await service.stopProxyServer()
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
        let server = LLMServer(
            config: config,
            modelService: ProxyTestModelService(),
            mcpService: svc,
            persist: { _ in }
        )
        let port = try await server.start()
        return (server, port)
    }

    private func mcpPost(
        port: Int,
        path: String,
        body: [String: Any],
        sessionID: String? = nil,
        authorization: String? = nil,
        session: URLSession = .shared
    ) async throws -> (Data, HTTPURLResponse) {
        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)\(path)")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("2025-11-25", forHTTPHeaderField: "MCP-Protocol-Version")
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        if let sid = sessionID {
            request.setValue(sid, forHTTPHeaderField: "MCP-Session-Id")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: request)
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

    private func initializeBody(id: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "method": "initialize",
            "params": [
                "protocolVersion": "2025-11-25",
                "capabilities": [:] as [String: Any],
                "clientInfo": ["name": "remote-test", "version": "1.0"]
            ] as [String: Any]
        ]
    }

    private func toolCallBody(id: String, name: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "method": "tools/call",
            "params": [
                "name": name,
                "arguments": [:] as [String: Any]
            ] as [String: Any]
        ]
    }

    private func toolText(in data: Data) -> String? {
        let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return ((payload?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String
    }

    // MARK: - Tests

    @Test("POST /mcp initialize returns 200 with MCP result")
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
                "protocolVersion": "2025-11-25",
                "capabilities": [:] as [String: Any],
                "clientInfo": ["name": "test", "version": "1.0"]
            ] as [String: Any]
        ]
        let (data, response) = try await mcpPost(port: port, path: "/mcp", body: body)
        #expect(response.statusCode == 200)

        let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let result = parsed?["result"] as? [String: Any]
        let serverInfo = result?["serverInfo"] as? [String: Any]
        #expect(serverInfo?["name"] as? String == "LLMServerPlus MCP Proxy")
        #expect(result?["protocolVersion"] as? String == "2025-11-25")
    }

    @Test("OpenCode-style remote reconnects can initialize independently")
    func remoteReconnectsCanInitializeIndependently() async throws {
        let service = MCPServiceManager(configuredServers: [])
        let (server, port) = try await makeServer(mcpService: service)
        defer { _ = makeServerStopTask(server) }

        let (_, probe) = try await mcpGet(port: port, path: "/mcp")
        #expect(probe.statusCode == 405)
        #expect(probe.value(forHTTPHeaderField: "Allow") == "POST")

        let firstClient = URLSession(configuration: .ephemeral)
        let secondClient = URLSession(configuration: .ephemeral)
        let first = try await mcpPost(
            port: port,
            path: "/mcp",
            body: initializeBody(id: "first-client"),
            session: firstClient
        )
        let second = try await mcpPost(
            port: port,
            path: "/mcp",
            body: initializeBody(id: "second-client"),
            session: secondClient
        )

        for (data, response) in [first, second] {
            #expect(response.statusCode == 200)
            let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            #expect(payload?["error"] == nil)
            let result = payload?["result"] as? [String: Any]
            #expect(result?["protocolVersion"] as? String == "2025-11-25")
        }
    }

    @Test("concurrent independent remote clients initialize and list tools")
    func concurrentRemoteClientsInitializeAndListTools() async throws {
        let service = MCPServiceManager(configuredServers: [])
        let (server, port) = try await makeServer(mcpService: service)
        defer { _ = makeServerStopTask(server) }

        let initializationResponses = try await withThrowingTaskGroup(
            of: (Data, HTTPURLResponse).self,
            returning: [(Data, HTTPURLResponse)].self
        ) { group in
            for clientIndex in 0 ..< 8 {
                group.addTask {
                    try await mcpPost(
                        port: port,
                        path: "/mcp",
                        body: initializeBody(id: "concurrent-client-\(clientIndex)"),
                        session: URLSession(configuration: .ephemeral)
                    )
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }

        for (data, response) in initializationResponses {
            #expect(response.statusCode == 200)
            let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            #expect(payload?["error"] == nil)
            #expect((payload?["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-11-25")
        }

        let listResponses = try await withThrowingTaskGroup(
            of: (Data, HTTPURLResponse).self,
            returning: [(Data, HTTPURLResponse)].self
        ) { group in
            for clientIndex in 0 ..< 8 {
                group.addTask {
                    try await mcpPost(
                        port: port,
                        path: "/mcp",
                        body: [
                            "jsonrpc": "2.0",
                            "id": "concurrent-list-\(clientIndex)",
                            "method": "tools/list",
                            "params": [:] as [String: Any]
                        ],
                        session: URLSession(configuration: .ephemeral)
                    )
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }

        for (data, response) in listResponses {
            #expect(response.statusCode == 200)
            let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            #expect(payload?["error"] == nil)
            #expect((payload?["result"] as? [String: Any])?["tools"] is [Any])
        }
    }

    @Test("POST /mcp tools/list returns registered tools")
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
        let (_, initResponse) = try await mcpPost(port: port, path: "/mcp", body: initBody)
        #expect(initResponse.statusCode == 200)

        // Step 2: tools/list (stateless: no session ID or initialized notification needed)
        let listBody: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "2",
            "method": "tools/list",
            "params": [:] as [String: Any]
        ]
        let (listData, listResponse) = try await mcpPost(port: port, path: "/mcp", body: listBody)
        #expect(listResponse.statusCode == 200)

        let parsed = try JSONSerialization.jsonObject(with: listData) as? [String: Any]
        let result = parsed?["result"] as? [String: Any]
        let tools = result?["tools"] as? [[String: Any]]
        #expect(tools?.contains { $0["name"] as? String == "echo_stub" } == true)
    }

    @Test("POST /mcp tools/call returns proxied tool result")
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

        let (data, response) = try await mcpPost(port: port, path: "/mcp", body: body)
        #expect(response.statusCode == 200)

        let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let result = parsed?["result"] as? [String: Any]
        let content = result?["content"] as? [[String: Any]]
        #expect(content?.first?["type"] as? String == "text")
        #expect(content?.first?["text"] as? String == "echo: hello")
        #expect(result?["isError"] == nil)
    }

    @Test("POST /mcp streams progress notifications before the tool result")
    func proxyStreamsProgressBeforeToolResult() async throws {
        let svc = try await StubProxyMCPService.withProgressTool()
        try await svc.startProxyServer()
        let (server, port) = try await makeServer(mcpService: svc)
        defer { _ = makeServerStopTask(server) }

        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "12",
            "method": "tools/call",
            "params": [
                "name": "progress_stub",
                "arguments": ["text": "hello"] as [String: Any],
                "_meta": ["progressToken": "tok"] as [String: Any]
            ] as [String: Any]
        ]

        let (data, response) = try await mcpPost(port: port, path: "/mcp", body: body)
        #expect(response.statusCode == 200)
        #expect(response.value(forHTTPHeaderField: "Content-Type")?.contains("text/event-stream") == true)

        let text = String(data: data, encoding: .utf8) ?? ""
        let notification = try #require(text.range(of: "notifications/progress"))
        let result = try #require(text.range(of: "progress: hello"))
        #expect(notification.lowerBound < result.lowerBound)
    }

    @Test("POST /mcp writes a buffered stream after its response head on every request")
    func proxyStreamsBufferedEventsAfterHead() async throws {
        let events = (1 ... 12).map { "event: message\ndata: {\"seq\":\($0)}\n\n" }
        let svc = await StubProxyMCPService.withBufferedStream(events: events)
        try await svc.startProxyServer()
        let (server, port) = try await makeServer(mcpService: svc)
        defer { _ = makeServerStopTask(server) }

        for _ in 0 ..< 60 {
            let (data, response) = try await mcpPost(port: port, path: "/mcp", body: toolCallBody(id: "1", name: "any"))
            #expect(response.statusCode == 200)
            #expect(String(data: data, encoding: .utf8) == events.joined())
        }
    }

    @Test("POST /mcp tools/call preserves structured content and meta")
    func proxyToolsCallPreservesStructuredContentAndMeta() async throws {
        let svc = try await StubProxyMCPService.withRichTool()
        try await svc.startProxyServer()
        let (server, port) = try await makeServer(mcpService: svc)
        defer { _ = makeServerStopTask(server) }

        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "4",
            "method": "tools/call",
            "params": [
                "name": "rich_stub",
                "arguments": ["text": "hello"] as [String: Any]
            ] as [String: Any]
        ]

        let (data, response) = try await mcpPost(port: port, path: "/mcp", body: body)
        #expect(response.statusCode == 200)

        let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let result = parsed?["result"] as? [String: Any]
        let content = result?["content"] as? [[String: Any]]
        let structuredContent = result?["structuredContent"] as? [String: Any]
        let meta = result?["_meta"] as? [String: Any]

        #expect(content?.count == 2)
        #expect(content?.first?["text"] as? String == "rich: hello")
        #expect(content?.last?["type"] as? String == "resource")
        #expect(structuredContent?["echoed"] as? String == "hello")
        #expect(structuredContent?["ok"] as? Bool == true)
        #expect(meta?["source"] as? String == "proxy-fixture")
    }

    @Test("POST /mcp tools/call against stdio-backed server preserves rich payloads")
    func proxyToolsCallAgainstSTDIOBackedServerPreservesRichPayloads() async throws {
        let scriptURL = try makeRichSTDIOProxyScript()
        defer { try? FileManager.default.removeItem(at: scriptURL) }

        let manager = MCPServiceManager(configuredServers: [
            MCPServerConfig(
                name: "rich",
                transport: .stdio,
                command: scriptURL.path,
                autoConnect: true
            )
        ])
        let (server, port) = try await makeServer(mcpService: manager)
        defer {
            _ = makeServerStopTask(server)
            _ = makeProxyStopTask(manager)
        }

        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "10",
            "method": "tools/call",
            "params": [
                "name": "rich_result",
                "arguments": ["text": "hello"] as [String: Any]
            ] as [String: Any]
        ]

        let (data, response) = try await mcpPost(port: port, path: "/mcp", body: body)
        #expect(response.statusCode == 200)

        let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let result = try #require(parsed?["result"] as? [String: Any])
        let content = try #require(result["content"] as? [[String: Any]])
        let structuredContent = try #require(result["structuredContent"] as? [String: Any])
        let meta = try #require(result["_meta"] as? [String: Any])
        let resource = try #require(content.last?["resource"] as? [String: Any])

        #expect(content.first?["text"] as? String == "rich: hello")
        #expect(content.last?["type"] as? String == "resource")
        #expect(resource["uri"] as? String == "file:///tmp/rich.txt")
        #expect(resource["mimeType"] as? String == "text/plain")
        #expect(resource["text"] as? String == "resource body")
        #expect(structuredContent["echoed"] as? String == "hello")
        #expect(structuredContent["ok"] as? Bool == true)
        #expect(meta["source"] as? String == "stdio-fixture")
        #expect(meta["executionTimeMs"] as? Double == 42)
    }

    @Test("POST /mcp unknown tool returns isError result")
    func proxyUnknownToolReturnsErrorResult() async throws {
        let scriptURL = try makeRichSTDIOProxyScript()
        defer { try? FileManager.default.removeItem(at: scriptURL) }

        let manager = MCPServiceManager(configuredServers: [
            MCPServerConfig(
                name: "rich",
                transport: .stdio,
                command: scriptURL.path,
                autoConnect: true
            )
        ])
        let (server, port) = try await makeServer(mcpService: manager)
        defer {
            _ = makeServerStopTask(server)
            _ = makeProxyStopTask(manager)
        }

        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "11",
            "method": "tools/call",
            "params": [
                "name": "rich_missing_tool",
                "arguments": [:] as [String: Any]
            ] as [String: Any]
        ]

        let (data, response) = try await mcpPost(port: port, path: "/mcp", body: body)
        #expect(response.statusCode == 200)

        let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let result = parsed?["result"] as? [String: Any]
        let content = result?["content"] as? [[String: Any]]
        #expect(result?["isError"] as? Bool == true)
        #expect(content?.first?["text"] as? String == "MCP tool not found: rich_missing_tool")
    }

    @Test("concurrent remote tool calls to same stdio-backed server succeed")
    func concurrentRemoteToolCallsToSameSTDIOBackedServerSucceed() async throws {
        let scriptURL = try makeRichSTDIOProxyScript()
        defer { try? FileManager.default.removeItem(at: scriptURL) }

        let manager = MCPServiceManager(configuredServers: [
            MCPServerConfig(
                name: "rich",
                transport: .stdio,
                command: scriptURL.path,
                autoConnect: true
            )
        ])
        let (server, port) = try await makeServer(mcpService: manager)
        defer {
            _ = makeServerStopTask(server)
            _ = makeProxyStopTask(manager)
        }

        async let first = mcpPost(port: port, path: "/mcp", body: [
            "jsonrpc": "2.0",
            "id": "12",
            "method": "tools/call",
            "params": [
                "name": "rich_result",
                "arguments": ["text": "hello"] as [String: Any]
            ] as [String: Any]
        ])
        async let second = mcpPost(port: port, path: "/mcp", body: [
            "jsonrpc": "2.0",
            "id": "13",
            "method": "tools/call",
            "params": [
                "name": "rich_upper_result",
                "arguments": ["text": "hello"] as [String: Any]
            ] as [String: Any]
        ])

        let ((firstData, firstResponse), (secondData, secondResponse)) = try await (first, second)
        #expect(firstResponse.statusCode == 200)
        #expect(secondResponse.statusCode == 200)

        let firstParsed = try JSONSerialization.jsonObject(with: firstData) as? [String: Any]
        let secondParsed = try JSONSerialization.jsonObject(with: secondData) as? [String: Any]
        let firstText = (
            (firstParsed?["result"] as? [String: Any])?["content"] as? [[String: Any]]
        )?.first?["text"] as? String
        let secondText = (
            (secondParsed?["result"] as? [String: Any])?["content"] as? [[String: Any]]
        )?.first?["text"] as? String
        #expect(firstText == "rich: hello")
        #expect(secondText == "HELLO")
    }

    @Test("independent remote tool calls overlap at a concurrent upstream")
    func independentRemoteToolCallsOverlapAtConcurrentUpstream() async throws {
        let scriptURL = try makeConcurrentSlowSTDIOProxyScript(sleepSeconds: 0.4)
        defer { try? FileManager.default.removeItem(at: scriptURL) }

        let manager = MCPServiceManager(configuredServers: [
            MCPServerConfig(
                name: "concurrent-slow",
                transport: .stdio,
                command: scriptURL.path,
                autoConnect: true,
                toolCallTimeoutSeconds: 2
            )
        ])
        let (server, port) = try await makeServer(mcpService: manager)
        defer {
            _ = makeServerStopTask(server)
            _ = makeProxyStopTask(manager)
        }

        let tools = try await manager.listTools()
        #expect(tools.tools.map(\.name) == ["concurrent_slow_wait"])
        let status = try await manager.status()
        #expect(status.servers.first?.lastError == nil)

        let clock = ContinuousClock()
        let start = clock.now
        async let first = mcpPost(port: port, path: "/mcp", body: toolCallBody(
            id: "slow-first",
            name: "concurrent_slow_wait"
        ))
        async let second = mcpPost(port: port, path: "/mcp", body: toolCallBody(
            id: "slow-second",
            name: "concurrent_slow_wait"
        ))
        let ((firstData, firstResponse), (secondData, secondResponse)) = try await (first, second)
        let elapsed = start.duration(to: clock.now)

        #expect(firstResponse.statusCode == 200)
        #expect(secondResponse.statusCode == 200)
        #expect(elapsed < .milliseconds(700))
        #expect(toolText(in: firstData) == "finished")
        #expect(toolText(in: secondData) == "finished")
    }

    @Test("POST /mcp tool call timeout returns error result")
    func proxyToolCallTimeoutReturnsErrorResult() async throws {
        let scriptURL = try makeSlowSTDIOProxyScript(sleepSeconds: 0.3)
        defer { try? FileManager.default.removeItem(at: scriptURL) }

        let manager = MCPServiceManager(configuredServers: [
            MCPServerConfig(
                name: "slow",
                transport: .stdio,
                command: scriptURL.path,
                autoConnect: true,
                toolCallTimeoutSeconds: 0.05
            )
        ])
        let (server, port) = try await makeServer(mcpService: manager)
        defer {
            _ = makeServerStopTask(server)
            _ = makeProxyStopTask(manager)
        }

        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "14",
            "method": "tools/call",
            "params": [
                "name": "slow_wait",
                "arguments": [:] as [String: Any]
            ] as [String: Any]
        ]

        let (data, response) = try await mcpPost(port: port, path: "/mcp", body: body)
        #expect(response.statusCode == 200)

        let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let result = parsed?["result"] as? [String: Any]
        let content = result?["content"] as? [[String: Any]]
        #expect(result?["isError"] as? Bool == true)
        #expect(content?.first?["text"] as? String == "MCP tool call timed out: wait")
    }

    @Test("GET /mcp returns 405 when the hub does not offer an SSE stream")
    func proxyMessagesGETIsExplicitlyUnsupported() async throws {
        let svc = StubProxyMCPService()
        try await svc.startProxyServer()
        let (server, port) = try await makeServer(mcpService: svc)
        defer { _ = makeServerStopTask(server) }

        let (data, response) = try await mcpGet(port: port, path: "/mcp")
        #expect(response.statusCode == 405)
        #expect(response.value(forHTTPHeaderField: "Allow") == "POST")

        let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let error = parsed?["error"] as? [String: Any]
        #expect(error?["message"] as? String == "Invalid Request: Method Not Allowed")
    }

    @Test("POST /mcp/messages is unavailable")
    func proxyLegacyMessagesPathIsUnavailable() async throws {
        let svc = StubProxyMCPService()
        try await svc.startProxyServer()
        let (server, port) = try await makeServer(mcpService: svc)
        defer { _ = makeServerStopTask(server) }

        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": "1",
            "method": "initialize",
            "params": [
                "protocolVersion": "2025-11-25",
                "capabilities": [:] as [String: Any],
                "clientInfo": ["name": "test", "version": "1.0"]
            ] as [String: Any]
        ]

        let (_, response) = try await mcpPost(port: port, path: "/mcp/messages", body: body)
        #expect(response.statusCode == 404)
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

        let (_, unauthorizedPost) = try await mcpPost(port: port, path: "/mcp", body: initBody)
        #expect(unauthorizedPost.statusCode == 401)

        let (_, authorizedPost) = try await mcpPost(
            port: port,
            path: "/mcp",
            body: initBody,
            authorization: "Bearer secret"
        )
        #expect(authorizedPost.statusCode == 200)

        let (_, unauthorizedGet) = try await mcpGet(port: port, path: "/mcp")
        #expect(unauthorizedGet.statusCode == 401)

        let (_, authorizedGet) = try await mcpGet(
            port: port,
            path: "/mcp",
            authorization: "Bearer secret"
        )
        #expect(authorizedGet.statusCode == 405)
    }

    @Test("MCP proxy returns 404 when MCP is disabled")
    func proxyReturns404WhenDisabled() async throws {
        let config = ServerConfig(port: 0, mcpEnabled: false)
        let server = LLMServer(
            config: config,
            modelService: ProxyTestModelService(),
            persist: { _ in }
        )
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
        let (_, response) = try await mcpPost(port: port, path: "/mcp", body: body)
        #expect(response.statusCode == 404)
    }

    @Test("MCP proxy accepts a remote Host header when the server is exposed")
    func proxyAcceptsRemoteHostHeaderWhenExposed() async throws {
        // Reproduces the remote-client-over-Tailscale topology: the server is exposed
        // (mcpAllowedHosts == ["*"], matching listenHost == "0.0.0.0") and the
        // client sends a Host header addressed to the server's Tailscale IP.
        // The MCP Streamable-HTTP proxy must not reject it with 421.
        let manager = MCPServiceManager(configuredServers: [], mcpAllowedHosts: ["*"])
        let (server, port) = try await makeServer(mcpService: manager)
        defer {
            _ = makeServerStopTask(server)
            _ = makeProxyStopTask(manager)
        }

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
        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/mcp")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // The Host header a remote Tailscale client would send to the host:5801.
        request.setValue("198.51.100.10:5801", forHTTPHeaderField: "Host")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)

        #expect(response is HTTPURLResponse)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)

        let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let serverInfo = (parsed?["result"] as? [String: Any])?["serverInfo"] as? [String: Any]
        #expect(serverInfo?["name"] as? String == "LLMServerPlus MCP Proxy")
    }

    @Test("LLMServer stop cleans up proxy transport")
    func serverStopCleansUpProxy() async throws {
        let svc = StubProxyMCPService()
        try await svc.startProxyServer()
        let (server, _) = try await makeServer(mcpService: svc)

        try await server.stop()

        let result = await svc.handleProxyRequest(method: "POST", path: "/mcp", headers: [:], body: nil)
        #expect(result == nil)
    }
}

// MARK: - Test Support Types

private final actor StubProxyMCPService: MCPService {
    private var proxyTransport: StatelessHTTPServerTransport?
    private var proxyServer: Server?
    private var proxyTask: Task<Void, Never>?
    private var hasEchoTool = false
    private var hasRichTool = false
    private var hasProgressTool = false
    private var bufferedStreamEvents: [String]?

    static func withEchoTool() async throws -> StubProxyMCPService {
        let svc = StubProxyMCPService()
        await svc.injectEchoTool()
        return svc
    }

    static func withRichTool() async throws -> StubProxyMCPService {
        let svc = StubProxyMCPService()
        await svc.injectRichTool()
        return svc
    }

    static func withProgressTool() async throws -> StubProxyMCPService {
        let svc = StubProxyMCPService()
        await svc.injectProgressTool()
        return svc
    }

    static func withBufferedStream(events: [String]) async -> StubProxyMCPService {
        let svc = StubProxyMCPService()
        await svc.bufferStream(events: events)
        return svc
    }

    func injectEchoTool() {
        hasEchoTool = true
    }

    func injectRichTool() {
        hasRichTool = true
    }

    func injectProgressTool() {
        hasProgressTool = true
    }

    func bufferStream(events: [String]) {
        bufferedStreamEvents = events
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
        let capturedHasRich = hasRichTool
        let capturedHasProgress = hasProgressTool
        await server.setHandler(for: ListTools.self) { _, _ in
            var tools: [Tool] = []
            if capturedHasEcho {
                tools.append(
                    Tool(
                        name: "echo_stub",
                        description: "Echoes input",
                        inputSchema: .object(["type": .string("object")])
                    )
                )
            }
            if capturedHasRich {
                tools.append(
                    Tool(
                        name: "rich_stub",
                        description: "Returns structured content and metadata",
                        inputSchema: .object(["type": .string("object")])
                    )
                )
            }
            if capturedHasProgress {
                tools.append(
                    Tool(
                        name: "progress_stub",
                        description: "Reports progress before echoing input",
                        inputSchema: .object(["type": .string("object")])
                    )
                )
            }
            return .init(tools: tools)
        }
        await server.setHandler(for: CallTool.self) { params, context in
            if capturedHasEcho, params.name == "echo_stub" {
                let text = params.arguments?["text"]?.stringValue ?? ""
                return .init(content: [.text("echo: \(text)")])
            }

            if capturedHasProgress, params.name == "progress_stub" {
                let text = params.arguments?["text"]?.stringValue ?? ""
                _ = try? await context.reportProgress(0.5, total: 1)
                return .init(content: [.text("progress: \(text)")])
            }

            if capturedHasRich, params.name == "rich_stub" {
                let text = params.arguments?["text"]?.stringValue ?? ""
                return .init(
                    content: [
                        .text(
                            "rich: \(text)",
                            annotations: nil,
                            meta: Metadata(fields: ["contentSource": .string("proxy-fixture")])
                        ),
                        .resource(
                            .init(
                                uri: "file:///tmp/rich.txt",
                                body: .text("resource body"),
                                mimeType: "text/plain",
                                meta: Metadata(fields: ["resourceSource": .string("proxy-fixture")])
                            ),
                            annotations: nil,
                            meta: Metadata(fields: ["wrapperSource": .string("proxy-fixture")])
                        )
                    ],
                    structuredContent: .object([
                        "echoed": .string(text),
                        "ok": .bool(true)
                    ]),
                    isError: false,
                    meta: Metadata(fields: ["source": .string("proxy-fixture")])
                )
            }

            return .init(
                content: [.text("Unknown tool")],
                isError: true
            )
        }
        proxyTask = Task.detached(priority: .userInitiated) {
            try? await server.start(transport: transport)
            try? await server.waitUntilFinished()
        }
        proxyServer = server
        proxyTransport = transport
    }

    func stopProxyServer() async {
        proxyTask?.cancel()
        proxyTask = nil
        if let s = proxyServer {
            await s.stop()
        }
        proxyServer = nil
        proxyTransport = nil
    }

    func handleProxyRequest(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?
    ) async -> HTTPResponse? {
        if let events = bufferedStreamEvents {
            let stream = AsyncThrowingStream<Data, Error> { continuation in
                for event in events {
                    continuation.yield(Data(event.utf8))
                }
                continuation.finish()
            }
            return HTTPResponse(statusCode: 200, headers: ["Content-Type": "text/event-stream"], body: .stream(stream))
        }
        guard let transport = proxyTransport else { return nil }
        let request = HTTPRequest(method: method, headers: headers, body: body, path: path)
        return await transport.handleRequest(request)
    }

    func status() async throws -> MCPStatusResponse {
        MCPStatusResponse(servers: [])
    }

    func serverStatus(name: String) async -> MCPServerSummary? {
        nil
    }

    func listTools() async throws -> MCPToolsResponse {
        MCPToolsResponse(servers: [], tools: [])
    }

    func searchTools(query: String, limit: Int, server: String?) async throws -> MCPToolSearchResponse {
        MCPToolSearchResponse(query: query, results: [])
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

private func makeRichSTDIOProxyScript() throws -> URL {
    let scriptURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("mcp-rich-proxy-\(UUID().uuidString).rb")
    let script = [
        "#!/usr/bin/env ruby",
        "require 'json'",
        "",
        "$stdout.sync = true",
        "",
        "def send_result(id, result)",
        "  puts JSON.dump({ 'jsonrpc' => '2.0', 'id' => id, 'result' => result })",
        "end",
        "",
        "STDIN.each_line do |line|",
        "  message = JSON.parse(line)",
        "",
        "  case message['method']",
        "  when 'initialize'",
        "    send_result(message['id'], {",
        "      'protocolVersion' => '2025-11-25',",
        "      'capabilities' => { 'tools' => {} },",
        "      'serverInfo' => { 'name' => 'rich-proxy', 'version' => '1.0.0' },",
        "    })",
        "  when 'notifications/initialized'",
        "    next",
        "  when 'tools/list'",
        "    send_result(message['id'], {",
        "      'tools' => [",
        "        {",
        "          'name' => 'rich_result',",
        "          'description' => 'Returns structured and resource payloads',",
        "          'inputSchema' => { 'type' => 'object', 'properties' => { 'text' => { 'type' => 'string' } } },",
        "        },",
        "        {",
        "          'name' => 'upper_result',",
        "          'description' => 'Uppercases text',",
        "          'inputSchema' => { 'type' => 'object', 'properties' => { 'text' => { 'type' => 'string' } } },",
        "        },",
        "      ],",
        "    })",
        "  when 'tools/call'",
        "    text = message.dig('params', 'arguments', 'text') || ''",
        "    case message.dig('params', 'name')",
        "    when 'rich_result'",
        "      send_result(message['id'], {",
        "        'content' => [",
        "          { 'type' => 'text', 'text' => \"rich: #{text}\" },",
        "          {",
        "            'type' => 'resource',",
        "            'resource' => {",
        "              'uri' => 'file:///tmp/rich.txt',",
        "              'mimeType' => 'text/plain',",
        "              'text' => 'resource body',",
        "            },",
        "          },",
        "        ],",
        "        'structuredContent' => { 'ok' => true, 'echoed' => text },",
        "        'isError' => false,",
        "        '_meta' => { 'executionTimeMs' => 42, 'source' => 'stdio-fixture' },",
        "      })",
        "    when 'upper_result'",
        "      sleep 0.05",
        "      send_result(message['id'], {",
        "        'content' => [{ 'type' => 'text', 'text' => text.upcase }],",
        "        'isError' => false,",
        "      })",
        "    else",
        "      send_result(message['id'], {",
        "        'content' => [{ 'type' => 'text', 'text' => \"Unknown tool: #{message.dig('params', 'name')}\" }],",
        "        'isError' => true,",
        "      })",
        "    end",
        "  end",
        "end"
    ].joined(separator: "\n")
    try script.write(to: scriptURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    return scriptURL
}

private func makeSlowSTDIOProxyScript(sleepSeconds: Double) throws -> URL {
    let scriptURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("mcp-slow-proxy-\(UUID().uuidString).rb")
    let script = [
        "#!/usr/bin/env ruby",
        "require 'json'",
        "",
        "$stdout.sync = true",
        "",
        "def send_result(id, result)",
        "  puts JSON.dump({ 'jsonrpc' => '2.0', 'id' => id, 'result' => result })",
        "end",
        "",
        "STDIN.each_line do |line|",
        "  message = JSON.parse(line)",
        "",
        "  case message['method']",
        "  when 'initialize'",
        "    send_result(message['id'], {",
        "      'protocolVersion' => '2025-11-25',",
        "      'capabilities' => { 'tools' => {} },",
        "      'serverInfo' => { 'name' => 'slow-proxy', 'version' => '1.0.0' },",
        "    })",
        "  when 'notifications/initialized'",
        "    next",
        "  when 'tools/list'",
        "    send_result(message['id'], {",
        "      'tools' => [{",
        "        'name' => 'wait',",
        "        'description' => 'Sleeps before responding',",
        "        'inputSchema' => { 'type' => 'object' },",
        "      }],",
        "    })",
        "  when 'tools/call'",
        "    sleep \(sleepSeconds)",
        "    send_result(message['id'], {",
        "      'content' => [{ 'type' => 'text', 'text' => 'finished' }],",
        "      'isError' => false,",
        "    })",
        "  end",
        "end"
    ].joined(separator: "\n")
    try script.write(to: scriptURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    return scriptURL
}

private func makeConcurrentSlowSTDIOProxyScript(sleepSeconds: Double) throws -> URL {
    let scriptURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("mcp-concurrent-slow-proxy-\(UUID().uuidString).rb")
    let script = [
        "#!/usr/bin/env ruby",
        "require 'json'",
        "",
        "$stdout.sync = true",
        "$stdout_mutex = Mutex.new",
        "",
        "def send_result(id, result)",
        "  $stdout_mutex.synchronize { puts JSON.dump({ 'jsonrpc' => '2.0', 'id' => id, 'result' => result }) }",
        "end",
        "",
        "STDIN.each_line do |line|",
        "  message = JSON.parse(line)",
        "",
        "  case message['method']",
        "  when 'initialize'",
        "    send_result(message['id'], {",
        "      'protocolVersion' => '2025-11-25',",
        "      'capabilities' => { 'tools' => {} },",
        "      'serverInfo' => { 'name' => 'concurrent-slow-proxy', 'version' => '1.0.0' },",
        "    })",
        "  when 'notifications/initialized'",
        "    next",
        "  when 'tools/list'",
        "    send_result(message['id'], {",
        "      'tools' => [{",
        "        'name' => 'wait',",
        "        'description' => 'Sleeps on a separate worker before responding',",
        "        'inputSchema' => { 'type' => 'object' },",
        "      }],",
        "    })",
        "  when 'tools/call'",
        "    request_id = message['id']",
        "    Thread.new do",
        "      sleep \(sleepSeconds)",
        "      send_result(request_id, {",
        "        'content' => [{ 'type' => 'text', 'text' => 'finished' }],",
        "        'isError' => false,",
        "      })",
        "    end",
        "  end",
        "end"
    ].joined(separator: "\n")
    try script.write(to: scriptURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    return scriptURL
}
