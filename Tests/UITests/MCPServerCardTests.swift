import Foundation
import LLMServerModels
@testable import LLMServerUI
import SwiftUI
import Testing

@MainActor
struct MCPServerCardTests {
    @Test("MCPServerCard can be created with a tool catalog for disclosure")
    func createWithToolCatalog() {
        let server = MCPServerConfig(
            name: "lightpanda-mcp",
            transport: .stdio,
            command: "/Users/user/bin/lightpanda-mcp"
        )
        let diagnostic = MCPServerDiagnostic(
            name: "lightpanda-mcp",
            connected: true,
            toolCount: 2,
            tools: [
                MCPToolDescriptor(
                    name: "lightpanda_mcp_navigate",
                    title: "Navigate",
                    description: "Navigate to a page",
                    inputSchema: .object([:])
                ),
                MCPToolDescriptor(
                    name: "lightpanda_mcp_screenshot",
                    title: "Screenshot",
                    description: "Capture the page",
                    inputSchema: .object([:])
                )
            ]
        )

        #expect(diagnostic.toolCount == 2)
        #expect(diagnostic.tools.map(\.name) == [
            "lightpanda_mcp_navigate",
            "lightpanda_mcp_screenshot"
        ])

        _ = MCPServerCard(
            server: server,
            diagnostic: diagnostic,
            onEdit: {},
            onRemove: {}
        )
    }

    @Test("MCPServerCard can be created without tools")
    func createWithoutTools() {
        let server = MCPServerConfig(name: "webdav", transport: .stdio, command: "/usr/bin/webdav-mcp")
        _ = MCPServerCard(
            server: server,
            diagnostic: MCPServerDiagnostic(name: "webdav", connected: false, toolCount: 0),
            onRemove: {}
        )
    }
}
