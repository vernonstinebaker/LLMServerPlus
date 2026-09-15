import Foundation
import Inference
import LLMServerModels
import NIOHTTP1

struct MCPHandler {
    private let mcpService: @Sendable () -> any MCPService

    init(mcpService: any MCPService) {
        self.init(mcpService: { mcpService })
    }

    init(mcpService: @escaping @Sendable () -> any MCPService) {
        self.mcpService = mcpService
    }

    func handleHealth() -> (HTTPResponseStatus, String) {
        let body = #"{"status":"ok"}"#
        return (.ok, body)
    }

    func handleStatus() async -> (HTTPResponseStatus, String) {
        do {
            let response = try await mcpService().status()
            return try (.ok, JSONCoding.encodeString(response))
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    func handleListTools() async -> (HTTPResponseStatus, String) {
        do {
            let response = try await mcpService().listTools()
            return try (.ok, JSONCoding.encodeString(response))
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    func handleSearchTools(queryItems: [URLQueryItem]) async -> (HTTPResponseStatus, String) {
        guard
            let query = queryItems.first(where: { $0.name == "q" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
            !query.isEmpty else
        {
            return (.badRequest, errorJSON("Missing search query"))
        }

        let rawLimit = queryItems.first(where: { $0.name == "limit" })?.value.flatMap(Int.init) ?? 10
        let limit = max(1, min(rawLimit, 50))
        let server = queryItems.first(where: { $0.name == "server" })?.value

        do {
            let response = try await mcpService().searchTools(query: query, limit: limit, server: server)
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
            let response = try await mcpService().callTool(name: request.name, arguments: request.arguments)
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
