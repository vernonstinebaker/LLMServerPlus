import Foundation
import Inference
import LLMServerModels
import NIOHTTP1

public struct MCPHandler {
    private let mcpService: any MCPService

    public init(mcpService: any MCPService) {
        self.mcpService = mcpService
    }

    public func handleHealth() -> (HTTPResponseStatus, String) {
        let body = #"{"status":"ok"}"#
        return (.ok, body)
    }

    public func handleStatus() async -> (HTTPResponseStatus, String) {
        do {
            let response = try await mcpService.status()
            return (.ok, try JSONCoding.encodeString(response))
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    public func handleListTools() async -> (HTTPResponseStatus, String) {
        do {
            let response = try await mcpService.listTools()
            return (.ok, try JSONCoding.encodeString(response))
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    public func handleCallTool(body: Data?) async -> (HTTPResponseStatus, String) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"))
        }

        guard let request = try? JSONCoding.decode(MCPCallRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid request body"))
        }

        do {
            let response = try await mcpService.callTool(name: request.name, arguments: request.arguments)
            return (.ok, try JSONCoding.encodeString(response))
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    private func errorJSON(_ message: String) -> String {
        let escaped = message.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: #"""#, with: #"\""#)
        return #"{"error":""# + escaped + #""}"#
    }
}
