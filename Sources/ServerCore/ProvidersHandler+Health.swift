import Foundation
import LLMServerModels

extension ProvidersHandler {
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

    static let defaultProbe: @Sendable (RemoteProviderConfig) async -> ProviderHealthEntry = { provider in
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
}
