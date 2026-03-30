import Foundation
import Inference
import NIOHTTP1
import LLMServerModels

struct MCPServersHandler {
    private let currentConfig: @Sendable () -> ServerConfig
    private let mutate: @Sendable (ServerConfig) async throws -> ServerConfig
    private let mcpService: (any MCPService)?

    init(
        currentConfig: @escaping @Sendable () -> ServerConfig,
        mutate: @escaping @Sendable (ServerConfig) async throws -> ServerConfig,
        mcpService: (any MCPService)?
    ) {
        self.currentConfig = currentConfig
        self.mutate = mutate
        self.mcpService = mcpService
    }

    func handleGet() async -> (HTTPResponseStatus, String) {
        let servers = currentConfig().mcpServers
        guard let data = try? JSONCoding.encode(servers),
              let json = String(data: data, encoding: .utf8) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleUpsert(body: Data?) async -> (HTTPResponseStatus, String) {
        guard let body else {
            return (.badRequest, #"{"error":"missing body"}"#)
        }
        guard let server = try? JSONCoding.decode(MCPServerConfig.self, from: body) else {
            return (.badRequest, #"{"error":"invalid JSON"}"#)
        }
        let config = currentConfig()
        var servers = config.mcpServers.filter { $0.name != server.name }
        servers.append(server)
        let updated = config.with(mcpServers: servers)
        guard let result = try? await mutate(updated) else {
            return (.internalServerError, #"{"error":"mutation failed"}"#)
        }
        guard let saved = result.mcpServers.first(where: { $0.name == server.name }),
              let data = try? JSONCoding.encode(saved),
              let json = String(data: data, encoding: .utf8) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleDelete(name: String) async -> (HTTPResponseStatus, String) {
        let config = currentConfig()
        guard config.mcpServers.contains(where: { $0.name == name }) else {
            return (.notFound, #"{"error":"mcp server not found"}"#)
        }
        let updated = config.with(mcpServers: config.mcpServers.filter { $0.name != name })
        _ = try? await mutate(updated)
        return (.noContent, "")
    }

    func handleServerHealth(name: String) async -> (HTTPResponseStatus, String) {
        let config = currentConfig()
        guard config.mcpServers.contains(where: { $0.name == name }) else {
            return (.notFound, #"{"error":"mcp server not found"}"#)
        }
        guard let service = mcpService else {
            return (.notFound, #"{"error":"mcp service unavailable"}"#)
        }
        guard let status = try? await service.status() else {
            return (.internalServerError, #"{"error":"status unavailable"}"#)
        }
        guard let summary = status.servers.first(where: { $0.name == name }) else {
            return (.notFound, #"{"error":"mcp server not found in service"}"#)
        }
        guard let data = try? JSONCoding.encode(summary),
              let json = String(data: data, encoding: .utf8) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }
}
