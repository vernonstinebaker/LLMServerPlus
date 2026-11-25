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

    /// Protocol kinds inferred from the provider name. Name inference is a
    /// deliberate policy: the registry builds the same way at startup, so a
    /// probe never disagrees with the serving client.
    enum ProviderProtocolKind: String, Sendable {
        case openAICompatible
        case anthropic
        case gemini

        static func kind(forProviderName name: String) -> ProviderProtocolKind {
            let lowered = name.lowercased()
            if lowered.contains("anthropic") || lowered.contains("claude") {
                return .anthropic
            }
            if lowered.contains("gemini") || lowered.contains("google") {
                return .gemini
            }
            return .openAICompatible
        }
    }

    static func probeRequest(for provider: RemoteProviderConfig) -> URLRequest? {
        probeRequest(for: provider, kind: ProviderProtocolKind.kind(forProviderName: provider.name))
    }

    static func probeRequest(
        for provider: RemoteProviderConfig,
        kind: ProviderProtocolKind
    ) -> URLRequest? {
        let trimmedBaseURL = provider.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let baseURL = URL(string: trimmedBaseURL), baseURL.host != nil else {
            return nil
        }
        let normalizedPath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var request: URLRequest
        switch kind {
        case .anthropic:
            let modelsURL = baseURL.appendingPathComponent(
                normalizedPath.hasSuffix("v1") ? "models" : "v1/models"
            )
            request = URLRequest(url: modelsURL, timeoutInterval: probeTimeoutSeconds)
            if let key = provider.resolvedAPIKey() {
                request.setValue(key, forHTTPHeaderField: "x-api-key")
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            }
        case .gemini:
            guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
                return nil
            }
            components.path = "/v1beta/models"
            var queryItems = components.queryItems ?? []
            if let key = provider.resolvedAPIKey() {
                queryItems.append(URLQueryItem(name: "key", value: key))
            }
            components.queryItems = queryItems
            guard let modelsURL = components.url else {
                return nil
            }
            request = URLRequest(url: modelsURL, timeoutInterval: probeTimeoutSeconds)
        case .openAICompatible:
            guard let modelsURL = URL(string: "\(trimmedBaseURL)/models") else {
                return nil
            }
            request = URLRequest(url: modelsURL, timeoutInterval: probeTimeoutSeconds)
            if let key = provider.resolvedAPIKey() {
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
        }
        applyCustomHeaders(provider.headers, to: &request)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return request
    }

    static func applyCustomHeaders(_ headers: [String: String], to request: inout URLRequest) {
        request.setValue(LLMServerIdentity.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        for (header, value) in headers {
            request.setValue(value, forHTTPHeaderField: header)
        }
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

    /// Only 2xx is healthy. Each failure class gets a distinct `lastError`.
    static func classifyProbeResponse(statusCode: Int) -> (reachable: Bool, lastError: String?) {
        if (200 ... 299).contains(statusCode) {
            return (true, nil)
        }
        switch statusCode {
        case 401, 403:
            return (false, "authentication failed (HTTP \(statusCode))")
        case 404:
            return (false, "models endpoint not found (HTTP 404)")
        case 429:
            return (false, "rate limited (HTTP 429)")
        case 500 ... 599:
            return (false, "provider server error (HTTP \(statusCode))")
        case 0:
            return (false, "no HTTP response")
        default:
            return (false, "unexpected status (HTTP \(statusCode))")
        }
    }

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
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let classification = classifyProbeResponse(statusCode: statusCode)
            return ProviderHealthEntry(
                name: provider.name,
                reachable: classification.reachable,
                latencyMs: latencyMs,
                lastError: classification.lastError
            )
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
        let providers = currentConfig().providers.map { $0.redacted() }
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
        let existing = config.providers.first { $0.name == provider.name }
        var providers = config.providers.filter { $0.name != provider.name }
        providers.append(provider.mergingSecrets(from: existing))
        let updated = config.with(providers: providers)
        guard let result = try? await mutate(updated) else {
            return (.internalServerError, #"{"error":"mutation failed"}"#)
        }
        guard
            let saved = result.providers.first(where: { $0.name == provider.name }),
            let data = try? JSONCoding.encode(saved.redacted()),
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
