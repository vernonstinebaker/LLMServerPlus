import Foundation
import LLMServerCLI
import LLMServerModels
import Testing

@Suite(.serialized)
struct LiveDaemonMCPE2ETests {
    private var liveDaemonMCPTestsEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_LIVE_DAEMON_MCP_TESTS"] == "1"
    }

    private func liveServerPort() throws -> Int {
        let config = try ServerConfig.load().get()
        return config.port
    }

    private func getJSON(port: Int, path: String) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(URL(string: "http://127.0.0.1:\(port)\(path)"))
        let (data, response) = try await URLSession.shared.data(from: url)
        return try (data, #require(response as? HTTPURLResponse))
    }

    private func postJSON(port: Int, path: String, body: Data) async throws -> (Data, HTTPURLResponse) {
        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)\(path)")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        return try (data, #require(response as? HTTPURLResponse))
    }

    @Test("live daemon exposes connected iMCP tool registry when enabled")
    func liveDaemonExposesConnectedIMCPTools() async throws {
        guard liveDaemonMCPTestsEnabled else {
            return
        }

        let port = try liveServerPort()
        let (_, healthResponse) = try await getJSON(port: port, path: "/health")
        #expect(healthResponse.statusCode == 200)

        let (statusData, statusResponse) = try await getJSON(port: port, path: "/mcp/status")
        #expect(statusResponse.statusCode == 200)

        let status = try JSONCoding.decode(MCPStatusResponse.self, from: statusData)
        let imcp = try #require(status.servers.first(where: { $0.name == "iMCP" }))
        #expect(imcp.connected)
        #expect(imcp.toolCount > 0)

        let (toolsData, toolsResponse) = try await getJSON(port: port, path: "/mcp/tools")
        #expect(toolsResponse.statusCode == 200)

        let tools = try JSONCoding.decode(MCPToolsResponse.self, from: toolsData)
        #expect(tools.tools.contains { $0.name == "imcp_reminders_fetch" })
    }

    @Test("live daemon can fetch reminders through iMCP when enabled")
    func liveDaemonCanFetchRemindersThroughIMCP() async throws {
        guard liveDaemonMCPTestsEnabled else {
            return
        }

        let port = try liveServerPort()
        let body = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": [
                "name": "imcp_reminders_fetch",
                "arguments": ["completed": false]
            ]
        ])

        let (data, response) = try await postJSON(port: port, path: "/mcp/messages", body: body)
        #expect(response.statusCode == 200)

        let payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let result = try #require(payload["result"] as? [String: Any])
        #expect((result["isError"] as? Bool) != true)

        let content = try #require(result["content"] as? [[String: Any]])
        let text = content.compactMap { $0["text"] as? String }.joined(separator: "\n")
        #expect(!text.isEmpty)
        #expect(text.contains("@type"))
    }
}
