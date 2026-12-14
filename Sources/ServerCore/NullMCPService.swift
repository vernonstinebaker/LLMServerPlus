import Foundation
import Inference
import LLMServerModels
import MCP

struct NullMCPService: MCPService {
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

    func callTool(name: String, arguments: JSONValue?) async throws -> MCPCallResponse {
        throw MCPServiceError.serverNotConnected("disabled")
    }
}
