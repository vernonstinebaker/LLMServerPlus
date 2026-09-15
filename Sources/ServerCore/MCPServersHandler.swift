import Foundation
import Inference
import LLMServerModels
import NIOHTTP1

struct MCPServersHandler {
    private let currentConfig: @Sendable () -> ServerConfig
    private let mutate: @Sendable (ServerConfig) async throws -> ServerConfig
    private let mcpServiceProvider: @Sendable () -> (any MCPService)?

    init(
        currentConfig: @escaping @Sendable () -> ServerConfig,
        mutate: @escaping @Sendable (ServerConfig) async throws -> ServerConfig,
        mcpService: (any MCPService)?,
        mcpServiceProvider: (@Sendable () -> (any MCPService)?)? = nil
    ) {
        self.currentConfig = currentConfig
        self.mutate = mutate
        let captured = mcpService
        self.mcpServiceProvider = mcpServiceProvider ?? { captured }
    }

    func handleGet() async -> (HTTPResponseStatus, String) {
        let servers = currentConfig().mcpServers.map { $0.redacted() }
        guard
            let data = try? JSONCoding.encode(servers),
            let json = String(data: data, encoding: .utf8) else
        {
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
        let existing = config.mcpServers.first { $0.name == server.name }
        var servers = config.mcpServers.filter { $0.name != server.name }
        servers.append(server.mergingSecrets(from: existing))
        let updated = config.with(mcpEnabled: true, mcpServers: servers)
        guard let result = try? await mutate(updated) else {
            return (.internalServerError, #"{"error":"mutation failed"}"#)
        }
        guard
            let saved = result.mcpServers.first(where: { $0.name == server.name }),
            let data = try? JSONCoding.encode(saved),
            let json = String(data: data, encoding: .utf8) else
        {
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
        do {
            _ = try await mutate(updated)
        } catch {
            return (.internalServerError, #"{"error":"mutation failed"}"#)
        }
        return (.noContent, "")
    }

    func handleServerHealth(name: String) async -> (HTTPResponseStatus, String) {
        let config = currentConfig()
        guard config.mcpServers.contains(where: { $0.name == name }) else {
            return (.notFound, #"{"error":"mcp server not found"}"#)
        }
        guard let service = mcpServiceProvider() else {
            return (.notFound, #"{"error":"mcp service unavailable"}"#)
        }
        guard let summary = await service.serverStatus(name: name) else {
            return (.notFound, #"{"error":"mcp server not found"}"#)
        }
        guard
            let data = try? JSONCoding.encode(summary),
            let json = String(data: data, encoding: .utf8) else
        {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }
}
