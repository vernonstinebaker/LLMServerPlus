import Foundation
import LLMServerModels
import NIOHTTP1

struct ProvidersHandler {
    static let probeTimeoutSeconds: TimeInterval = 5

    private let currentConfig: @Sendable () -> ServerConfig
    private let mutate: @Sendable (ServerConfig) async throws -> ServerConfig
    private let probe: @Sendable (RemoteProviderConfig) async -> ProviderHealthEntry

    init(
        currentConfig: @escaping @Sendable () -> ServerConfig,
        mutate: @escaping @Sendable (ServerConfig) async throws -> ServerConfig,
        probe: (@Sendable (RemoteProviderConfig) async -> ProviderHealthEntry)? = nil
    ) {
        self.currentConfig = currentConfig
        self.mutate = mutate
        self.probe = probe ?? Self.defaultProbe
    }

    static func probeRequest(for provider: RemoteProviderConfig) -> URLRequest? {
        let trimmedBaseURL = provider.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let baseURL = URL(string: trimmedBaseURL) else {
            return nil
        }
        let normalizedPath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let modelsPath = normalizedPath.hasSuffix("v1") ? "models" : "v1/models"
        let modelsURL = baseURL.appendingPathComponent(modelsPath)
        var request = URLRequest(url: modelsURL, timeoutInterval: probeTimeoutSeconds)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        if let key = provider.resolvedAPIKey() {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    static func probeSessionConfiguration() -> URLSessionConfiguration {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = probeTimeoutSeconds
        cfg.timeoutIntervalForResource = probeTimeoutSeconds
        cfg.httpMaximumConnectionsPerHost = 1
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return cfg
    }

    private static let probeSession = URLSession(configuration: probeSessionConfiguration())

    private static let defaultProbe: @Sendable (RemoteProviderConfig) async -> ProviderHealthEntry = { provider in
        guard let request = probeRequest(for: provider) else {
            return ProviderHealthEntry(
                name: provider.name,
                reachable: false,
                latencyMs: nil,
                lastError: "invalid base URL"
            )
        }
        let start = Date()
        do {
            let (_, response) = try await probeSession.data(for: request)
            let latencyMs = Date().timeIntervalSince(start) * 1000
            let reachable = (response as? HTTPURLResponse).map { $0.statusCode < 500 } ?? false
            return ProviderHealthEntry(name: provider.name, reachable: reachable, latencyMs: latencyMs, lastError: nil)
        } catch {
            return ProviderHealthEntry(
                name: provider.name,
                reachable: false,
                latencyMs: nil,
                lastError: error.localizedDescription
            )
        }
    }

    func handleGet() async -> (HTTPResponseStatus, String) {
        let providers = currentConfig().providers
        guard
            let data = try? JSONCoding.encode(providers),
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
        guard let provider = try? JSONCoding.decode(RemoteProviderConfig.self, from: body) else {
            return (.badRequest, #"{"error":"invalid JSON"}"#)
        }
        if let urlError = RemoteProviderConfig.validateBaseURL(provider.baseURL) {
            return (.badRequest, #"{"error":"\#(urlError)"}"#)
        }
        let config = currentConfig()
        var providers = config.providers.filter { $0.name != provider.name }
        providers.append(provider)
        let updated = config.with(providers: providers)
        guard let result = try? await mutate(updated) else {
            return (.internalServerError, #"{"error":"mutation failed"}"#)
        }
        guard
            let saved = result.providers.first(where: { $0.name == provider.name }),
            let data = try? JSONCoding.encode(saved),
            let json = String(data: data, encoding: .utf8) else
        {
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
        let entries = await withTaskGroup(of: ProviderHealthEntry.self) { group in
            for p in providers {
                group.addTask { await probe(p) }
            }
            var results: [ProviderHealthEntry] = []
            for await entry in group {
                results.append(entry)
            }
            return results
        }
        let sorted = entries.sorted { $0.name < $1.name }
        let response = ProvidersHealthResponse(providers: sorted)
        guard
            let data = try? JSONCoding.encode(response),
            let json = String(data: data, encoding: .utf8) else
        {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleHealth(name: String) async -> (HTTPResponseStatus, String) {
        let config = currentConfig()
        guard let provider = config.providers.first(where: { $0.name == name }) else {
            return (.notFound, #"{"error":"provider not found"}"#)
        }
        let entry = await probe(provider)
        guard
            let data = try? JSONCoding.encode(entry),
            let json = String(data: data, encoding: .utf8) else
        {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }
}
