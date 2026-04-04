import Foundation
import Inference
import LLMServerModels
import Testing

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

    @Test("server config round trips MCP servers")
    func configRoundTrip() throws {
        let config = ServerConfig(
            mcpEnabled: true,
            mcpServers: [
                .init(
                    name: "webdav",
                    transport: .stdio,
                    command: "/Users/vds/bin/webdav-mcp",
                    environment: ["WEBDAV_URL": "http://orangepi:8080/remote.php/dav/files/bot"]
                ),
                .init(name: "playwright", transport: .streamableHTTP, url: "http://vdsmini:8931/mcp")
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
        let manager = MCPServiceManager(modelService: StubModelService(), configuredServers: servers)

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
        let manager = MCPServiceManager(modelService: StubModelService(), configuredServers: servers)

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
        let manager = MCPServiceManager(modelService: StubModelService(), configuredServers: [server])

        let statusResponse = try await manager.status()

        let summary = try #require(statusResponse.servers.first)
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
        let manager = MCPServiceManager(modelService: StubModelService(), configuredServers: [server])

        let summary = try await manager.listToolsForServer("missing")

        #expect(summary.name == "missing")
        #expect(!summary.connected)
        #expect(summary.tools != nil)
        #expect(summary.tools?.isEmpty == true)
    }

    @Test("listToolsForServer throws for unknown server name")
    func listToolsForServerThrowsForUnknown() async throws {
        let manager = MCPServiceManager(modelService: StubModelService(), configuredServers: [])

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
            modelService: StubModelService(),
            configuredServers: [server],
            connectTimeout: .milliseconds(200)
        )

        let statusResponse = try await manager.status()

        let summary = try #require(statusResponse.servers.first)
        #expect(!summary.connected)
        #expect(summary.lastError != nil)
        #expect(summary.lastError?.contains("sleep-cmd") == true)
    }
}

private struct StubModelService: ModelService {
    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "stub",
            created: 0,
            model: request.model,
            choices: [.init(index: 0, message: .init(role: "assistant", content: .text("ok")), finishReason: "stop")]
        )
    }

    func streamChat(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        AsyncThrowingStream { continuation in continuation.finish() }
    }
}
