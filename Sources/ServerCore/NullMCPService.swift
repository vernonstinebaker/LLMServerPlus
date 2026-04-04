import Foundation
import Inference
import LLMServerModels

struct NullMCPService: MCPService {
    func startStdioServer() async throws {}
    func stopStdioServer() async {}
    func refreshServers(_ servers: [MCPServerConfig]) async {}
    func status() async throws -> MCPStatusResponse {
        MCPStatusResponse(servers: [])
    }

    func listTools() async throws -> MCPToolsResponse {
        MCPToolsResponse(servers: [], tools: [])
    }

    func listToolsForServer(_ name: String) async throws -> MCPServerSummary {
        throw MCPServiceError.invalidConfiguration("MCP disabled")
    }

    func callTool(name: String, arguments: JSONValue?) async throws -> MCPCallResponse {
        throw MCPServiceError.serverNotConnected("disabled")
    }
}
