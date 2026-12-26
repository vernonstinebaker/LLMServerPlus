import Foundation
import LLMServerModels
import MCP
@testable import ServerCore
import Testing

@Suite(.serialized)
struct MCPServiceTests {
    @Test("sanitizes MCP tool prefixes")
    func sanitizesToolPrefix() {
        #expect(MCPServerConfig.sanitizedToolPrefix("WebDAV Server") == "webdav_server")
        #expect(MCPServerConfig.sanitizedToolPrefix("playwright-mcp") == "playwright_mcp")
    }

    @Test("avoids duplicating an existing tool prefix")
    func avoidsDuplicateToolPrefix() {
        let config = MCPServerConfig(name: "vikunja", transport: .stdio, command: "/tmp/vikunja-mcp")
        #expect(config.prefixedToolName(for: "vikunja_get_current_user") == "vikunja_get_current_user")
        #expect(config.prefixedToolName(for: "list_projects") == "vikunja_list_projects")
    }

    @Test("a proxied stream keeps its server until the response follows the notifications", .timeLimit(.minutes(1)))
    func proxiedStreamStopsServerAfterResponse() async throws {
        let transport = StatelessHTTPServerTransport()
        let server = Server(
            name: "stream-proxy",
            version: "0.1.0",
            capabilities: .init(tools: .init())
        )
        await server.setHandler(for: CallTool.self) { _, context in
            _ = try? await context.reportProgress(0.5, total: 1)
            return .init(content: [.text("done")])
        }
        try await server.start(transport: transport)

        let body = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": "1",
            "method": "tools/call",
            "params": [
                "name": "any",
                "arguments": [String: String](),
                "_meta": ["progressToken": "token"] as [String: Any]
            ] as [String: Any]
        ])
        let request = HTTPRequest(
            method: "POST",
            headers: [
                "Accept": "application/json, text/event-stream",
                "Content-Type": "application/json",
                "MCP-Protocol-Version": "2025-11-25"
            ],
            body: body,
            path: "/mcp"
        )

        let response = await MCPServiceManager.serve(request, on: server, transport: transport)
        guard case let .stream(stream) = response.body else {
            Issue.record("expected a streamed response")
            return
        }

        var events: [String] = []
        for try await data in stream {
            events.append(String(data: data, encoding: .utf8) ?? "")
        }

        #expect(events.count == 2)
        #expect(events.first?.contains("notifications/progress") == true)
        #expect(events.last?.contains("done") == true)
        try await server.waitUntilFinished()
    }

    @Test("server config round trips MCP servers")
    func configRoundTrip() throws {
        let config = ServerConfig(
            mcpEnabled: true,
            mcpServers: [
                .init(
                    name: "webdav",
                    transport: .stdio,
                    command: "~/bin/webdav-mcp",
                    environment: ["WEBDAV_URL": "http://your-webdav.example:8080/remote.php/dav/files/user"]
                ),
                .init(name: "playwright", transport: .streamableHTTP, url: "http://localhost:8931/mcp")
            ]
        )

        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.mcpEnabled)
        #expect(decoded.mcpServers.count == 2)
        #expect(decoded.mcpServers[0].transport == .stdio)
        #expect(decoded.mcpServers[1].transport == .streamableHTTP)
    }

    @Test("status returns all configured servers even when one fails to connect")
    func statusReturnsAllServersOnPartialFailure() async throws {
        let servers: [MCPServerConfig] = [
            .init(name: "bad-server-1", transport: .stdio, command: "/nonexistent/binary-a", autoConnect: true),
            .init(name: "bad-server-2", transport: .stdio, command: "/nonexistent/binary-b", autoConnect: true)
        ]
        let manager = MCPServiceManager(configuredServers: servers)

        let statusResponse = try await manager.status()

        #expect(statusResponse.servers.count == 2)
        #expect(statusResponse.servers.allSatisfy { !$0.connected })
    }

    @Test("failed server connection does not prevent other servers from attempting connection")
    func failedConnectionDoesNotBlockOthers() async throws {
        let servers: [MCPServerConfig] = [
            .init(name: "server-a", transport: .stdio, command: "/nonexistent/binary-a", autoConnect: true),
            .init(name: "server-b", transport: .stdio, command: "/nonexistent/binary-b", autoConnect: true)
        ]
        let manager = MCPServiceManager(configuredServers: servers)

        let tools = try await manager.listTools()

        #expect(tools.servers.count == 2)
        #expect(tools.servers.allSatisfy { !$0.connected })
        #expect(tools.servers.allSatisfy { $0.lastError != nil })
    }

    @Test("status records lastError when stdio binary does not exist")
    func statusRecordsLastErrorForMissingBinary() async throws {
        let server = MCPServerConfig(
            name: "missing",
            transport: .stdio,
            command: "/nonexistent/binary",
            autoConnect: true
        )
        let manager = MCPServiceManager(configuredServers: [server])

        let summary = try await manager.listToolsForServer("missing")

        #expect(!summary.connected)
        #expect(summary.lastError != nil)
    }

    @Test("listToolsForServer returns summary with empty tools for disconnected server")
    func listToolsForServerReturnsDisconnectedSummary() async throws {
        let server = MCPServerConfig(
            name: "missing",
            transport: .stdio,
            command: "/nonexistent/binary",
            autoConnect: true
        )
        let manager = MCPServiceManager(configuredServers: [server])

        let summary = try await manager.listToolsForServer("missing")

        #expect(summary.name == "missing")
        #expect(!summary.connected)
        #expect(summary.tools != nil)
        #expect(summary.tools?.isEmpty == true)
    }

    @Test("listTools includes fallback tool descriptors from stored state")
    func listToolsIncludesFallbackDescriptorsFromState() async throws {
        let server = MCPServerConfig(name: "lightpanda-mcp", transport: .stdio, command: "/bin/echo")
        let manager = MCPServiceManager(
            configuredServers: [server],
            initialStates: [
                server.id: MCPServerState(
                    id: server.id,
                    isConnected: true,
                    toolCount: 2,
                    toolNames: ["lightpanda_mcp_navigate", "lightpanda_mcp_screenshot"]
                )
            ]
        )

        let response = try await manager.listTools()

        #expect(response.servers.first?.toolCount == 2)
        #expect(response.servers.first?.tools?.map(\.name) == ["lightpanda_mcp_navigate", "lightpanda_mcp_screenshot"])
        #expect(response.tools.map(\.name) == ["lightpanda_mcp_navigate", "lightpanda_mcp_screenshot"])
    }

    @Test("listToolsForServer includes fallback tool descriptors from stored state")
    func listToolsForServerIncludesFallbackDescriptorsFromState() async throws {
        let server = MCPServerConfig(name: "lightpanda-mcp", transport: .stdio, command: "/bin/echo")
        let manager = MCPServiceManager(
            configuredServers: [server],
            initialStates: [
                server.id: MCPServerState(
                    id: server.id,
                    isConnected: true,
                    toolCount: 2,
                    toolNames: ["lightpanda_mcp_navigate", "lightpanda_mcp_screenshot"]
                )
            ]
        )

        let summary = try await manager.listToolsForServer("lightpanda-mcp")

        #expect(summary.toolCount == 2)
        #expect(summary.tools?.map(\.name) == ["lightpanda_mcp_navigate", "lightpanda_mcp_screenshot"])
    }

    @Test("initial summaries preserve MCP tool metadata")
    func initialSummariesPreserveToolMetadata() async throws {
        let server = MCPServerConfig(name: "webdav", transport: .stdio, command: "/bin/echo", toolPrefix: "webdav")
        let manager = MCPServiceManager(
            configuredServers: [server],
            initialSummaries: [
                MCPServerSummary(
                    id: server.id,
                    name: server.name,
                    connected: true,
                    toolCount: 1,
                    tools: [
                        MCPToolDescriptor(
                            name: "webdav_list_files",
                            title: "List Files",
                            description: "List files in a directory",
                            inputSchema: .object(["type": .string("object")]),
                            outputSchema: .object(["type": .string("object")]),
                            annotations: .init(title: "Browse Files", readOnlyHint: true, idempotentHint: true),
                            icons: [.init(src: "https://example.com/icons/folder.png", mimeType: "image/png")],
                            meta: .object(["source": .string("fixture")])
                        )
                    ]
                )
            ]
        )

        let response = try await manager.listTools()

        let tool = try #require(response.tools.first)
        #expect(tool.name == "webdav_list_files")
        #expect(tool.title == "List Files")
        #expect(tool.annotations?.title == "Browse Files")
        #expect(tool.icons?.first?.src == "https://example.com/icons/folder.png")
        #expect(tool.meta == .object(["source": .string("fixture")]))
    }

    @Test("listToolsForServer throws for unknown server name")
    func listToolsForServerThrowsForUnknown() async {
        let manager = MCPServiceManager(configuredServers: [])

        await #expect(throws: MCPServiceError.self) {
            _ = try await manager.listToolsForServer("ghost")
        }
    }

    @Test("records connection timeout error when stdio server does not respond")
    func recordsTimeoutErrorForHangingProcess() async throws {
        let server = MCPServerConfig(
            name: "sleep-cmd",
            transport: .stdio,
            command: "/bin/sleep",
            arguments: ["10"],
            autoConnect: true
        )
        let manager = MCPServiceManager(
            configuredServers: [server],
            connectTimeout: .milliseconds(200)
        )

        let summary = try await manager.listToolsForServer("sleep-cmd")

        #expect(!summary.connected)
        #expect(summary.lastError != nil)
        #expect(summary.lastError?.contains("sleep-cmd") == true)
    }

    @Test("connection timeout tears down hanging stdio subprocess")
    func timeoutDisconnectsHangingSTDIOProcess() async throws {
        let marker = UUID().uuidString
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-timeout-hang-\(marker).sh")
        let script = [
            "#!/bin/zsh",
            "exec -a mcp-timeout-hang-\(marker) /bin/sleep 30"
        ].joined(separator: "\n")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: scriptURL) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let server = MCPServerConfig(
            name: "timeout-cleanup",
            transport: .stdio,
            command: scriptURL.path,
            autoConnect: true
        )
        let manager = MCPServiceManager(
            configuredServers: [server],
            connectTimeout: .milliseconds(200)
        )

        _ = try await manager.listToolsForServer("timeout-cleanup")

        try await Task.sleep(for: .milliseconds(100))
        let processIDs = try runningProcessIDs(matching: marker)
        #expect(processIDs.isEmpty)
    }

    @Test("legacy stdio command string is split into executable and arguments")
    func legacySTDIOCommandStringStillConnects() async throws {
        let server = MCPServerConfig(
            name: "lightpanda-legacy",
            transport: .stdio,
            command: "~/bin/lightpanda-mcp mcp",
            autoConnect: true
        )
        let manager = MCPServiceManager(configuredServers: [server])

        let summary = try await manager.listToolsForServer("lightpanda-legacy")

        #expect(summary.connected)
        #expect(summary.toolCount > 0)

        await manager.stopProxyServer()
    }

    @Test("stdio servers inside app bundles prelaunch the companion app")
    func appBundleSTDIOCommandPrelaunchesCompanionApp() async throws {
        let marker = UUID().uuidString
        let bundleRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("FakeIMCP-\(marker).app", isDirectory: true)
        let executableDirectory = bundleRoot.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let executableURL = executableDirectory.appendingPathComponent("fake-imcp")
        try FileManager.default.createDirectory(at: executableDirectory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: bundleRoot)
        }

        final class AppLaunchRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var path: String?

            func record(_ value: String) {
                lock.lock()
                path = value
                lock.unlock()
            }

            func currentPath() -> String? {
                lock.lock()
                defer { lock.unlock() }
                return path
            }
        }

        let recorder = AppLaunchRecorder()
        let server = MCPServerConfig(
            name: "fake-imcp",
            transport: .stdio,
            command: executableURL.path,
            autoConnect: true
        )
        let manager = MCPServiceManager(
            configuredServers: [server],
            connectTimeout: .seconds(2),
            appLauncher: { url in
                recorder.record(url.path)
            }
        )

        let summary = try await manager.listToolsForServer("fake-imcp")

        #expect(summary.connected == false)
        #expect(summary.lastError != nil)
        #expect(recorder.currentPath() == bundleRoot.path)

        await manager.stopProxyServer()
    }

    @Test("failed tool listing disconnects stdio process before retry")
    func failedToolListingDisconnectsSTDIOProcessBeforeRetry() async throws {
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-fail-list-tools-\(UUID().uuidString).sh")
        let script = [
            "#!/bin/zsh",
            "read line",
            "printf '%s\\n' '{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{},\"serverInfo\":{\"name\":\"fail-list-tools\",\"version\":\"1.0.0\"}}}'",
            "read line",
            "printf '%s\\n' '{\"jsonrpc\":\"2.0\",\"id\":1,\"error\":{\"code\":-32601,\"message\":\"tools/list not supported\"}}'",
            "sleep 30"
        ].joined(separator: "\n")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: scriptURL) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let server = MCPServerConfig(
            name: "fail-list-tools",
            transport: .stdio,
            command: scriptURL.path,
            autoConnect: true
        )
        let manager = MCPServiceManager(
            configuredServers: [server],
            connectTimeout: .milliseconds(500)
        )

        _ = try await manager.listToolsForServer("fail-list-tools")
        try await Task.sleep(for: .milliseconds(100))
        let firstSummary = try await manager.listToolsForServer("fail-list-tools")
        try await Task.sleep(for: .milliseconds(100))
        let secondSummary = try await manager.listToolsForServer("fail-list-tools")

        #expect(!firstSummary.connected)
        #expect(!secondSummary.connected)
        #expect(firstSummary.lastError != nil)
        #expect(secondSummary.lastError != nil)

        await manager.stopProxyServer()
    }

    @Test("concurrent connect and tool call share the same in-flight stdio connection")
    func concurrentConnectAndToolCallShareInFlightConnection() async throws {
        let marker = UUID().uuidString
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-delayed-connect-\(marker).rb")
        let script = [
            "#!/usr/bin/env ruby",
            "require 'json'",
            "",
            "$stdout.sync = true",
            "",
            "def send(id, result)",
            "  puts JSON.dump({ 'jsonrpc' => '2.0', 'id' => id, 'result' => result })",
            "end",
            "",
            "STDIN.each_line do |line|",
            "  message = JSON.parse(line)",
            "",
            "  case message['method']",
            "  when 'initialize'",
            "    sleep 0.25",
            "    send(message['id'], {",
            "      'protocolVersion' => '2025-11-25',",
            "      'capabilities' => { 'tools' => {} },",
            "      'serverInfo' => { 'name' => 'delayed-connect', 'version' => '1.0.0' },",
            "    })",
            "  when 'notifications/initialized'",
            "    next",
            "  when 'tools/list'",
            "    send(message['id'], {",
            "      'tools' => [{",
            "        'name' => 'echo',",
            "        'description' => 'Echoes input',",
            "        'inputSchema' => {",
            "          'type' => 'object',",
            "          'properties' => { 'text' => { 'type' => 'string' } },",
            "        },",
            "      }],",
            "    })",
            "  when 'tools/call'",
            "    send(message['id'], {",
            "      'content' => [{ 'type' => 'text', 'text' => 'hello' }],",
            "    })",
            "    exit 0",
            "  end",
            "end"
        ].joined(separator: "\n")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: scriptURL) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let server = MCPServerConfig(
            name: "delayed",
            transport: .stdio,
            command: scriptURL.path,
            autoConnect: true
        )
        let manager = MCPServiceManager(
            configuredServers: [server],
            connectTimeout: .seconds(2)
        )

        async let toolsResponse = manager.listTools()
        async let callResponse = manager.callTool(name: "delayed_echo", arguments: .object(["text": .string("hello")]))

        let (tools, call) = try await (toolsResponse, callResponse)
        #expect(tools.tools.contains { $0.name == "delayed_echo" })
        #expect(call.content.first?.text == "hello")

        await manager.stopProxyServer()
    }

    @Test("callTool can route inferred prefixed tool while registry refresh is stale")
    func callToolRoutesInferredPrefixedToolWhenRegistryIsStale() async throws {
        let marker = UUID().uuidString
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-stale-registry-\(marker).rb")
        let script = [
            "#!/usr/bin/env ruby",
            "require 'json'",
            "",
            "$stdout.sync = true",
            "",
            "def send(id, result)",
            "  puts JSON.dump({ 'jsonrpc' => '2.0', 'id' => id, 'result' => result })",
            "end",
            "",
            "STDIN.each_line do |line|",
            "  message = JSON.parse(line)",
            "",
            "  case message['method']",
            "  when 'initialize'",
            "    send(message['id'], {",
            "      'protocolVersion' => '2025-11-25',",
            "      'capabilities' => { 'tools' => {} },",
            "      'serverInfo' => { 'name' => 'stale-registry', 'version' => '1.0.0' },",
            "    })",
            "  when 'notifications/initialized'",
            "    next",
            "  when 'tools/list'",
            "    send(message['id'], { 'tools' => [] })",
            "  when 'tools/call'",
            "    if message.dig('params', 'name') == 'echo'",
            "      send(message['id'], { 'content' => [{ 'type' => 'text', 'text' => 'hello' }] })",
            "      exit 0",
            "    end",
            "  end",
            "end"
        ].joined(separator: "\n")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: scriptURL) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let server = MCPServerConfig(
            name: "stale",
            transport: .stdio,
            command: scriptURL.path,
            autoConnect: true
        )
        let manager = MCPServiceManager(configuredServers: [server], connectTimeout: .seconds(2))

        let response = try await manager.callTool(name: "stale_echo", arguments: .object(["text": .string("hello")]))

        #expect(response.content.first?.text == "hello")

        await manager.stopProxyServer()
    }

    @Test("callTool preserves structured content and top-level meta from stdio server")
    func callToolPreservesStructuredContentAndMeta() async throws {
        let scriptURL = try makeSTDIOFixtureScript(name: "mcp-rich-result")
        defer { try? FileManager.default.removeItem(at: scriptURL) }

        let server = MCPServerConfig(
            name: "rich",
            transport: .stdio,
            command: scriptURL.path,
            autoConnect: true
        )
        let manager = MCPServiceManager(
            configuredServers: [server],
            connectTimeout: .seconds(2)
        )

        let response = try await manager.callTool(
            name: "rich_result",
            arguments: .object(["text": .string("hello")])
        )

        #expect(response.content.count == 2)
        #expect(response.content.first?.text == "rich: hello")
        #expect(response.content.last?.type == "image")
        #expect(response.structuredContent == .object([
            "echoed": .string("hello"),
            "ok": .bool(true)
        ]))
        #expect(response.meta == .object([
            "executionTimeMs": .number(42),
            "source": .string("stdio-fixture")
        ]))
        #expect(response.isError == false)

        await manager.stopProxyServer()
    }

    @Test("tool registry refresh removes stale tools after server tool list changes")
    func toolRegistryRefreshRemovesStaleToolsAfterServerToolListChanges() async throws {
        let scriptURL = try makeRotatingToolListFixtureScript()
        defer { try? FileManager.default.removeItem(at: scriptURL) }

        let server = MCPServerConfig(
            name: "rotating",
            transport: .stdio,
            command: scriptURL.path,
            autoConnect: true
        )
        let manager = MCPServiceManager(
            configuredServers: [server],
            connectTimeout: .seconds(2)
        )

        let initialTools = try await manager.listTools()
        #expect(initialTools.tools.map(\.name) == ["rotating_alpha"])

        let refreshedCall = try await manager.callTool(name: "rotating_beta", arguments: nil)
        #expect(refreshedCall.content.first?.text == "beta")

        let refreshedTools = try await manager.listTools()
        #expect(refreshedTools.tools.map(\.name) == ["rotating_beta"])
        let summary = try #require(refreshedTools.servers.first)
        #expect(summary.toolCount == 1)
        #expect(summary.tools?.map(\.name) == ["rotating_beta"])

        await manager.stopProxyServer()
    }

    @Test("tool refresh failure clears stale tools and records lastError")
    func toolRefreshFailureClearsStaleToolsAndRecordsLastError() async throws {
        let scriptURL = try makeFailingRefreshFixtureScript()
        let stateURL = URL(fileURLWithPath: scriptURL.path + ".state")
        defer {
            try? FileManager.default.removeItem(at: scriptURL)
            try? FileManager.default.removeItem(at: stateURL)
        }

        let server = MCPServerConfig(
            name: "unstable",
            transport: .stdio,
            command: scriptURL.path,
            autoConnect: true
        )
        let manager = MCPServiceManager(
            configuredServers: [server],
            connectTimeout: .seconds(2)
        )

        let initialTools = try await manager.listTools()
        #expect(initialTools.tools.map(\.name) == ["unstable_alpha"])

        await #expect(throws: MCPServiceError.self) {
            _ = try await manager.callTool(name: "unstable_missing", arguments: nil)
        }

        let status = try await manager.status()
        let summary = try #require(status.servers.first)
        #expect(summary.connected == false)
        #expect(summary.toolCount == 0)
        #expect(summary.lastError != nil)

        let tools = try await manager.listTools()
        #expect(tools.tools.isEmpty)
        #expect(tools.servers.first?.tools?.isEmpty == true)

        await manager.stopProxyServer()
    }

    @Test("disabled server removes its tools from aggregate listing")
    func disabledServerRemovesItsToolsFromAggregateListing() async throws {
        let enabledScriptURL = try makeNamedToolFixtureScript(
            serverName: "enabled",
            toolName: "alpha",
            responseText: "enabled"
        )
        let disabledScriptURL = try makeNamedToolFixtureScript(
            serverName: "disabled",
            toolName: "beta",
            responseText: "disabled"
        )
        defer {
            try? FileManager.default.removeItem(at: enabledScriptURL)
            try? FileManager.default.removeItem(at: disabledScriptURL)
        }

        let enabledServer = MCPServerConfig(
            name: "enabled",
            transport: .stdio,
            command: enabledScriptURL.path,
            autoConnect: true
        )
        let disabledServer = MCPServerConfig(
            name: "disabled",
            enabled: false,
            transport: .stdio,
            command: disabledScriptURL.path,
            autoConnect: true
        )
        let manager = MCPServiceManager(configuredServers: [enabledServer, disabledServer], connectTimeout: .seconds(2))

        let tools = try await manager.listTools()
        #expect(tools.tools.map(\.name) == ["enabled_alpha"])
        #expect(tools.servers.count == 2)
        let disabledSummary = try #require(tools.servers.first(where: { $0.name == "disabled" }))
        #expect(disabledSummary.connected == false)
        #expect(disabledSummary.toolCount == 0)
        #expect(disabledSummary.tools?.isEmpty == true)

        await manager.stopProxyServer()
    }

    @Test("tool call to healthy server succeeds while another server is broken")
    func toolCallToHealthyServerSucceedsWhileAnotherServerIsBroken() async throws {
        let healthyScriptURL = try makeNamedToolFixtureScript(
            serverName: "healthy",
            toolName: "echo",
            responseText: "hello"
        )
        defer { try? FileManager.default.removeItem(at: healthyScriptURL) }

        let healthyServer = MCPServerConfig(
            name: "healthy",
            transport: .stdio,
            command: healthyScriptURL.path,
            autoConnect: true
        )
        let brokenServer = MCPServerConfig(
            name: "broken",
            transport: .stdio,
            command: "/nonexistent/binary-broken",
            autoConnect: true
        )
        let manager = MCPServiceManager(configuredServers: [healthyServer, brokenServer], connectTimeout: .seconds(2))

        let response = try await manager.callTool(name: "healthy_echo", arguments: nil)
        #expect(response.content.first?.text == "hello")

        let status = try await manager.status()
        let brokenSummary = try #require(status.servers.first(where: { $0.name == "broken" }))
        #expect(brokenSummary.connected == false)
        #expect(brokenSummary.lastError != nil)

        await manager.stopProxyServer()
    }

    // MARK: - MCP Proxy Host Header Validation

    @Test("handleProxyRequest rejects non-localhost Host by default (DNS-rebinding protection)")
    func handleProxyRequestRejectsNonLocalhostHostByDefault() async throws {
        // Default-constructed manager: inherits the swift-sdk's localhost-only
        // OriginValidator, so a Tailscale/remote Host header must be rejected with 421.
        let manager = MCPServiceManager(configuredServers: [])

        let response = try await postInitialize(via: manager, host: "198.51.100.10:5801")

        let resp = try #require(response)
        #expect(resp.statusCode == 421)
        let body = String(data: resp.bodyData ?? Data(), encoding: .utf8) ?? ""
        #expect(body.contains("Host header not allowed"))

        await manager.stopProxyServer()
    }

    @Test("handleProxyRequest GET returns 405 Method Not Allowed")
    func handleProxyRequestGETReturns405() async throws {
        let manager = MCPServiceManager(configuredServers: [], mcpAllowedHosts: ["*"])
        let response = await manager.handleProxyRequest(
            method: "GET",
            path: "/mcp",
            headers: [
                "Host": "127.0.0.1:5801",
                "Accept": "text/event-stream"
            ],
            body: nil
        )
        let resp = try #require(response)
        #expect(resp.statusCode == 405)
        #expect(resp.headers["Allow"] == "POST" || resp.headers["allow"] == "POST")
        await manager.stopProxyServer()
    }

    @Test("handleProxyRequest accepts non-localhost Host when allowedHosts opens it")
    func handleProxyRequestAcceptsNonLocalhostHostWhenAllowed() async throws {
        // Manager opened to any Host (matches an --expose / 0.0.0.0 deployment):
        // the same Tailscale Host header now reaches the proxy successfully.
        let manager = MCPServiceManager(configuredServers: [], mcpAllowedHosts: ["*"])

        let response = try await postInitialize(via: manager, host: "198.51.100.10:5801")

        let resp = try #require(response)
        #expect(resp.statusCode == 200)
        let body = String(data: resp.bodyData ?? Data(), encoding: .utf8) ?? ""
        #expect(body.contains("LLMServerPlus MCP Proxy"))

        await manager.stopProxyServer()
    }

    /// Builds and POSTs an MCP `initialize` request through `handleProxyRequest`
    /// with the given `Host` header. This mirrors the real `/mcp` flow
    /// exercised by remote MCP clients (e.g. a remote client over Tailscale).
    private func postInitialize(
        via manager: MCPServiceManager,
        host: String
    ) async throws -> HTTPResponse? {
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
        let bodyData = try JSONSerialization.data(withJSONObject: body)

        return await manager.handleProxyRequest(
            method: "POST",
            path: "/mcp",
            headers: [
                "Host": host,
                "Content-Type": "application/json",
                "Accept": "application/json"
            ],
            body: bodyData
        )
    }

    @Test("independent proxy clients can each initialize a stateless transport")
    func independentProxyClientsCanEachInitialize() async throws {
        let manager = MCPServiceManager(configuredServers: [])

        let first = try #require(await postInitialize(via: manager, host: "127.0.0.1:5801"))
        let second = try #require(await postInitialize(via: manager, host: "127.0.0.1:5801"))

        #expect(first.statusCode == 200)
        #expect(second.statusCode == 200)
        #expect(String(data: first.bodyData ?? Data(), encoding: .utf8)?.contains("LLMServerPlus MCP Proxy") == true)
        #expect(String(data: second.bodyData ?? Data(), encoding: .utf8)?.contains("LLMServerPlus MCP Proxy") == true)

        await manager.stopProxyServer()
    }
}

private func runningProcessIDs(matching term: String) throws -> [Int] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    process.arguments = ["-f", term]

    let output = Pipe()
    process.standardOutput = output
    process.standardError = Pipe()

    try process.run()
    process.waitUntilExit()

    guard process.terminationStatus == 0 else {
        return []
    }

    let data = output.fileHandleForReading.readDataToEndOfFile()
    let text = String(bytes: data, encoding: .utf8) ?? ""
    return text
        .split(separator: "\n")
        .compactMap { Int($0) }
}

private func makeSTDIOFixtureScript(name: String) throws -> URL {
    let scriptURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(name)-\(UUID().uuidString).rb")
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
        "      'serverInfo' => { 'name' => 'rich-result', 'version' => '1.0.0' },",
        "    })",
        "  when 'notifications/initialized'",
        "    next",
        "  when 'tools/list'",
        "    send_result(message['id'], {",
        "      'tools' => [{",
        "        'name' => 'rich_result',",
        "        'description' => 'Returns rich MCP result payloads',",
        "        'inputSchema' => {",
        "          'type' => 'object',",
        "          'properties' => { 'text' => { 'type' => 'string' } },",
        "        },",
        "      }],",
        "    })",
        "  when 'tools/call'",
        "    text = message.dig('params', 'arguments', 'text') || ''",
        "    send_result(message['id'], {",
        "      'content' => [",
        "        {",
        "          'type' => 'text',",
        "          'text' => \"rich: #{text}\",",
        "          '_meta' => { 'contentSource' => 'stdio-fixture' },",
        "        },",
        "        {",
        "          'type' => 'image',",
        "          'data' => 'aGVsbG8=',",
        "          'mimeType' => 'text/plain',",
        "          '_meta' => { 'imageSource' => 'stdio-fixture' },",
        "        },",
        "      ],",
        "      'structuredContent' => { 'ok' => true, 'echoed' => text },",
        "      'isError' => false,",
        "      '_meta' => { 'executionTimeMs' => 42, 'source' => 'stdio-fixture' },",
        "    })",
        "  end",
        "end"
    ].joined(separator: "\n")

    try script.write(to: scriptURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    return scriptURL
}

private func makeRotatingToolListFixtureScript() throws -> URL {
    let scriptURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("mcp-rotating-tools-\(UUID().uuidString).rb")
    let script = [
        "#!/usr/bin/env ruby",
        "require 'json'",
        "",
        "$stdout.sync = true",
        "list_calls = 0",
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
        "      'serverInfo' => { 'name' => 'rotating-tools', 'version' => '1.0.0' },",
        "    })",
        "  when 'notifications/initialized'",
        "    next",
        "  when 'tools/list'",
        "    list_calls += 1",
        "    tool_name = list_calls == 1 ? 'alpha' : 'beta'",
        "    send_result(message['id'], {",
        "      'tools' => [{",
        "        'name' => tool_name,",
        "        'description' => 'Rotating tool',",
        "        'inputSchema' => { 'type' => 'object' },",
        "      }],",
        "    })",
        "  when 'tools/call'",
        "    text = case message.dig('params', 'name')",
        "           when 'alpha' then 'alpha'",
        "           when 'beta' then 'beta'",
        "           else 'unknown'",
        "           end",
        "    send_result(message['id'], {",
        "      'content' => [{ 'type' => 'text', 'text' => text }],",
        "      'isError' => false,",
        "    })",
        "  end",
        "end"
    ].joined(separator: "\n")

    try script.write(to: scriptURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    return scriptURL
}

private func makeFailingRefreshFixtureScript() throws -> URL {
    let scriptURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("mcp-failing-refresh-\(UUID().uuidString).rb")
    let statePath = scriptURL.path + ".state"
    let script = [
        "#!/usr/bin/env ruby",
        "require 'json'",
        "",
        "$stdout.sync = true",
        "STATE_PATH = \(statePath.debugDescription)",
        "",
        "def send_result(id, result)",
        "  puts JSON.dump({ 'jsonrpc' => '2.0', 'id' => id, 'result' => result })",
        "end",
        "",
        "def send_error(id, message)",
        "  puts JSON.dump({ 'jsonrpc' => '2.0', 'id' => id, 'error' => { 'code' => -32603, 'message' => message } })",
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
        "      'serverInfo' => { 'name' => 'failing-refresh', 'version' => '1.0.0' },",
        "    })",
        "  when 'notifications/initialized'",
        "    next",
        "  when 'tools/list'",
        "    list_calls = File.exist?(STATE_PATH) ? File.read(STATE_PATH).to_i : 0",
        "    list_calls += 1",
        "    File.write(STATE_PATH, list_calls.to_s)",
        "    if list_calls == 1",
        "      send_result(message['id'], {",
        "        'tools' => [{",
        "          'name' => 'alpha',",
        "          'description' => 'Initial tool',",
        "          'inputSchema' => { 'type' => 'object' },",
        "        }],",
        "      })",
        "    else",
        "      send_error(message['id'], 'forced tools/list failure')",
        "    end",
        "  when 'tools/call'",
        "    send_result(message['id'], {",
        "      'content' => [{ 'type' => 'text', 'text' => 'alpha' }],",
        "      'isError' => false,",
        "    })",
        "  end",
        "end"
    ].joined(separator: "\n")

    try script.write(to: scriptURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    return scriptURL
}

private func makeNamedToolFixtureScript(serverName: String, toolName: String, responseText: String) throws -> URL {
    let scriptURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("mcp-named-tool-\(serverName)-\(UUID().uuidString).rb")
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
        "      'serverInfo' => { 'name' => \(serverName.debugDescription), 'version' => '1.0.0' },",
        "    })",
        "  when 'notifications/initialized'",
        "    next",
        "  when 'tools/list'",
        "    send_result(message['id'], {",
        "      'tools' => [{",
        "        'name' => \(toolName.debugDescription),",
        "        'description' => 'Fixture tool',",
        "        'inputSchema' => { 'type' => 'object' },",
        "      }],",
        "    })",
        "  when 'tools/call'",
        "    send_result(message['id'], {",
        "      'content' => [{ 'type' => 'text', 'text' => \(responseText.debugDescription) }],",
        "      'isError' => false,",
        "    })",
        "  end",
        "end"
    ].joined(separator: "\n")

    try script.write(to: scriptURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    return scriptURL
}
