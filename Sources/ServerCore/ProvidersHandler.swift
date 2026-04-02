import Foundation
import NIOHTTP1
import LLMServerModels

struct ProvidersHandler {
    private let currentConfig: @Sendable () -> ServerConfig
    private let mutate: @Sendable (ServerConfig) async throws -> ServerConfig

    init(
        currentConfig: @escaping @Sendable () -> ServerConfig,
        mutate: @escaping @Sendable (ServerConfig) async throws -> ServerConfig
    ) {
        self.currentConfig = currentConfig
        self.mutate = mutate
    }

    func handleGet() async -> (HTTPResponseStatus, String) {
        let providers = currentConfig().providers
        guard let data = try? JSONCoding.encode(providers),
              let json = String(data: data, encoding: .utf8) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleUpsert(body: Data?) async -> (HTTPResponseStatus, String) {
        guard let body else {
            return (.badRequest, #"{"error":"missing body"}"#)
        }
        guard let provider = try? JSONCoding.decode(RemoteProviderConfig.self, from: body) else {
            return (.badRequest, #"{"error":"invalid JSON"}"#)
        }
        let config = currentConfig()
        var providers = config.providers.filter { $0.name != provider.name }
        providers.append(provider)
        let updated = config.with(providers: providers)
        guard let result = try? await mutate(updated) else {
            return (.internalServerError, #"{"error":"mutation failed"}"#)
        }
        guard let saved = result.providers.first(where: { $0.name == provider.name }),
              let data = try? JSONCoding.encode(saved),
              let json = String(data: data, encoding: .utf8) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleDelete(name: String) async -> (HTTPResponseStatus, String) {
        let config = currentConfig()
        guard config.providers.contains(where: { $0.name == name }) else {
            return (.notFound, #"{"error":"provider not found"}"#)
        }
        let updated = config.with(providers: config.providers.filter { $0.name != name })
        do {
            _ = try await mutate(updated)
        } catch {
            return (.internalServerError, #"{"error":"mutation failed"}"#)
        }
        return (.noContent, "")
    }

    func handleAllHealth() async -> (HTTPResponseStatus, String) {
        let providers = currentConfig().providers
        let entries = providers.map { p in
            ProviderHealthEntry(name: p.name, reachable: false, latencyMs: nil)
        }
        let response = ProvidersHealthResponse(providers: entries)
        guard let data = try? JSONCoding.encode(response),
              let json = String(data: data, encoding: .utf8) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleHealth(name: String) async -> (HTTPResponseStatus, String) {
        let config = currentConfig()
        guard let provider = config.providers.first(where: { $0.name == name }) else {
            return (.notFound, #"{"error":"provider not found"}"#)
        }
        let entry = ProviderHealthEntry(name: provider.name, reachable: false, latencyMs: nil)
        guard let data = try? JSONCoding.encode(entry),
              let json = String(data: data, encoding: .utf8) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }
}

struct ProviderHealthEntry: Codable, Sendable {
    let name: String
    let reachable: Bool
    let latencyMs: Double?

    init(name: String, reachable: Bool, latencyMs: Double?) {
        self.name = name
        self.reachable = reachable
        self.latencyMs = latencyMs
    }
}

struct ProvidersHealthResponse: Codable, Sendable {
    let providers: [ProviderHealthEntry]
}
