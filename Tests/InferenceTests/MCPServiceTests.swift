import Foundation
import Testing
import Inference
import LLMServerModels

@Suite("MCPService Tests")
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
                .init(name: "webdav", transport: .stdio, command: "/Users/vds/bin/webdav-mcp", environment: ["WEBDAV_URL": "http://orangepi:8080/remote.php/dav/files/bot"]),
                .init(name: "playwright", transport: .streamableHTTP, url: "http://vdsmini:8931/mcp"),
            ]
        )

        let data = try JSONCoding.encode(config)
        let decoded = try JSONCoding.decode(ServerConfig.self, from: data)
        #expect(decoded.mcpEnabled)
        #expect(decoded.mcpServers.count == 2)
        #expect(decoded.mcpServers[0].transport == .stdio)
        #expect(decoded.mcpServers[1].transport == .streamableHTTP)
    }
}
