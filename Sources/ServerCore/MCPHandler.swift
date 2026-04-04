import Foundation
import Inference
import LLMServerModels
import NIOHTTP1

struct MCPHandler {
    private let mcpService: any MCPService

    init(mcpService: any MCPService) {
        self.mcpService = mcpService
    }

    func handleHealth() -> (HTTPResponseStatus, String) {
        let body = #"{"status":"ok"}"#
        return (.ok, body)
    }

    func handleStatus() async -> (HTTPResponseStatus, String) {
        do {
            let response = try await mcpService.status()
            return try (.ok, JSONCoding.encodeString(response))
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    func handleListTools() async -> (HTTPResponseStatus, String) {
        do {
            let response = try await mcpService.listTools()
            return try (.ok, JSONCoding.encodeString(response))
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    func handleCallTool(body: Data?) async -> (HTTPResponseStatus, String) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"))
        }

        guard let request = try? JSONCoding.decode(MCPCallRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid request body"))
        }

        do {
            let response = try await mcpService.callTool(name: request.name, arguments: request.arguments)
            return try (.ok, JSONCoding.encodeString(response))
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"error":{"message":"\#(escaped)","type":"server_error"}}"#
    }
}
