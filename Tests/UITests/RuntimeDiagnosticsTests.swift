import LLMServerModels
import LLMServerUI
import Testing

struct RuntimeDiagnosticsTests {
    @Test("aggregate MCP state treats idle servers as unknown")
    func aggregateIdleServersAsUnknown() {
        let diagnostics = [
            MCPServerDiagnostic(name: "a", connected: false, toolCount: 0),
            MCPServerDiagnostic(name: "b", connected: false, toolCount: 0)
        ]
        #expect(MCPDiagnosticsAggregation.aggregateState(diagnostics) == .unknown)
    }

    @Test("aggregate MCP state treats failed servers as unhealthy")
    func aggregateFailedServersAsUnhealthy() {
        let diagnostics = [
            MCPServerDiagnostic(name: "a", connected: false, toolCount: 0, lastError: "connection refused"),
            MCPServerDiagnostic(name: "b", connected: false, toolCount: 0)
        ]
        #expect(MCPDiagnosticsAggregation.aggregateState(diagnostics) == .unhealthy)
    }

    @Test("aggregate MCP state treats all connected servers as healthy")
    func aggregateConnectedServersAsHealthy() {
        let diagnostics = [
            MCPServerDiagnostic(name: "a", connected: true, toolCount: 2),
            MCPServerDiagnostic(name: "b", connected: true, toolCount: 1)
        ]
        #expect(MCPDiagnosticsAggregation.aggregateState(diagnostics) == .healthy)
    }

    @Test("aggregate MCP state treats partial connectivity as degraded")
    func aggregatePartialConnectivityAsDegraded() {
        let diagnostics = [
            MCPServerDiagnostic(name: "a", connected: true, toolCount: 2),
            MCPServerDiagnostic(name: "b", connected: false, toolCount: 0, lastError: "timeout")
        ]
        #expect(MCPDiagnosticsAggregation.aggregateState(diagnostics) == .degraded)
    }

    @Test("aggregate MCP state treats empty diagnostics as unavailable")
    func aggregateEmptyAsUnavailable() {
        #expect(MCPDiagnosticsAggregation.aggregateState([]) == .unavailable)
    }

    @Test("cache snapshots keep previously fetched tool names")
    func mergePreservesToolsFromConnectedSnapshot() {
        let navigate = MCPToolDescriptor(
            name: "webdav_list",
            description: "List files",
            inputSchema: .object([:])
        )
        let previous = [
            MCPServerDiagnostic(
                name: "webdav",
                connected: true,
                toolCount: 1,
                tools: [navigate]
            )
        ]
        let incoming = [
            MCPServerDiagnostic(name: "webdav", connected: true, toolCount: 1)
        ]

        let merged = MCPDiagnosticsAggregation.mergePreservingTools(
            previous: previous,
            incoming: incoming
        )

        #expect(merged.first?.tools.map(\.name) == ["webdav_list"])
        #expect(merged.first?.tools.first?.description == "List files")
    }

    @Test("cache snapshots drop tools when the catalog size changes")
    func mergeDropsToolsWhenToolCountChanges() {
        let previous = [
            MCPServerDiagnostic(
                name: "webdav",
                connected: true,
                toolCount: 1,
                tools: [
                    MCPToolDescriptor(
                        name: "webdav_list",
                        description: nil,
                        inputSchema: .object([:])
                    )
                ]
            )
        ]
        let incoming = [
            MCPServerDiagnostic(name: "webdav", connected: true, toolCount: 2)
        ]

        let merged = MCPDiagnosticsAggregation.mergePreservingTools(
            previous: previous,
            incoming: incoming
        )

        #expect(merged.first?.tools.isEmpty == true)
        #expect(merged.first?.toolCount == 2)
    }
}
