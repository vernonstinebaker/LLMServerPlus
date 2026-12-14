import Foundation
import LLMServerModels

public enum ServerAPIClient {
    public enum ModelUnloadResult: Sendable {
        case unloaded(ModelUnloadResponse?)
        case inferenceActive
        case failed(statusCode: Int)
    }

    public static func isEndpointReachable(config: ServerConfig) async -> Bool {
        guard let url = config.localURL(path: "/health") else { return false }
        var request = config.authorizedRequest(url: url, timeoutInterval: 1.5)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    public static func unloadCachedModels(config: ServerConfig) async throws -> ModelUnloadResult {
        guard let url = config.localURL(path: "/v1/models/unload") else {
            throw URLError(.badURL)
        }
        let request = config.authorizedRequest(url: url, method: "POST", timeoutInterval: 30)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        switch http.statusCode {
        case 200:
            return .unloaded(try? JSONCoding.decode(ModelUnloadResponse.self, from: data))
        case 409:
            return .inferenceActive
        default:
            return .failed(statusCode: http.statusCode)
        }
    }

    public static func fetchLogResponse(from url: URL, config: ServerConfig) async throws -> RequestLogResponse {
        let request = config.authorizedRequest(url: url, timeoutInterval: 3)
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONCoding.decode(RequestLogResponse.self, from: data)
    }

    public static func fetchProviderModels(config: ServerConfig, providerName: String) async -> [LocalModelInfo]? {
        await fetchModels(config: config, path: "/v1/providers/\(providerName)/models", timeout: 30)
    }

    public static func fetchModels(
        config: ServerConfig,
        path: String,
        timeout: TimeInterval
    ) async -> [LocalModelInfo]? {
        guard let url = config.localURL(path: path) else { return nil }
        let request = config.authorizedRequest(url: url, timeoutInterval: timeout)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            let models = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: data)
            return models.data.map { LocalModelInfo(id: $0.id, name: $0.id, path: "", sizeBytes: 0) }
        } catch {
            return nil
        }
    }

    public static func loadRuntimeDiagnostics(
        config: ServerConfig,
        includeModels: Bool = false
    ) async -> RuntimeDiagnostics {
        let endpointReachable = await isEndpointReachable(config: config)
        guard endpointReachable else {
            return RuntimeDiagnostics(
                endpointReachable: false,
                providerState: config.providers.isEmpty ? .unavailable : .unhealthy
            )
        }

        async let providerResult = loadProviderDiagnostics(config: config)
        async let cacheResult = loadCacheStats(config: config)
        async let localRuntimeResult: LocalRuntimeDiagnostics? = loadDiagnostics(
            config: config,
            path: "/v1/diagnostics/runtime"
        )
        async let memoryResult: MemoryDiagnostics? = loadDiagnostics(
            config: config,
            path: "/v1/diagnostics/memory"
        )
        async let modelsResult: ModelsDiagnostics? = includeModels ? loadModelsDiagnostics(config: config) : nil
        async let benchmarksResult = loadBenchmarkDiagnostics(config: config)
        let (providers, cache, runtime, memory, models, benchmarks) = await (
            providerResult,
            cacheResult,
            localRuntimeResult,
            memoryResult,
            modelsResult,
            benchmarksResult
        )

        return RuntimeDiagnostics(
            endpointReachable: endpointReachable,
            providerState: aggregateProviderState(providers),
            providerDetails: providers,
            cacheStats: cache,
            localRuntime: runtime,
            memory: memory,
            models: models,
            benchmarks: benchmarks
        )
    }
}
