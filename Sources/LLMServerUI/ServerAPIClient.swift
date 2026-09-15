import Foundation
import LLMServerModels
import ModelListing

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
        guard let url = config.localURL(path: path) else {
            return nil
        }
        let request = config.authorizedRequest(url: url, timeoutInterval: timeout)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            let models = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: data)
            return models.data.map { model in
                LocalModelInfo(id: model.id, name: model.id, path: "", sizeBytes: 0)
            }
        } catch {
            return nil
        }
    }

    public static func loadRuntimeDiagnostics(
        config: ServerConfig,
        includeModels: Bool = false,
        includeMCP: Bool = false
    ) async -> RuntimeDiagnostics {
        let endpointReachable = await isEndpointReachable(config: config)
        guard endpointReachable else {
            return RuntimeDiagnostics(
                endpointReachable: false,
                providerState: config.providers.isEmpty ? .unavailable : .unhealthy,
                mcpState: config.mcpServers.contains(where: \.enabled) ? .unknown : .unavailable
            )
        }

        async let providerResult = loadProviderDiagnostics(config: config)
        async let mcpResult: [MCPServerDiagnostic] = includeMCP
            ? loadMCPDiagnostics(config: config, connect: false)
            : []
        async let cacheResult = loadCacheStats(config: config)
        async let localRuntimeResult = loadLocalRuntimeDiagnostics(config: config)
        async let memoryResult = loadMemoryDiagnostics(config: config)
        async let modelsResult: ModelsDiagnostics? = includeModels
            ? loadModelsDiagnostics(config: config)
            : nil
        async let benchmarksResult = loadBenchmarkDiagnostics(config: config)
        let (providers, mcp, cache, runtime, memory, models, benchmarks) = await (
            providerResult,
            mcpResult,
            cacheResult,
            localRuntimeResult,
            memoryResult,
            modelsResult,
            benchmarksResult
        )

        return RuntimeDiagnostics(
            endpointReachable: endpointReachable,
            providerState: aggregateProviderState(providers),
            mcpState: MCPDiagnosticsAggregation.aggregateState(mcp),
            providerDetails: providers,
            mcpDetails: mcp,
            cacheStats: cache,
            localRuntime: runtime,
            memory: memory,
            models: models,
            benchmarks: benchmarks
        )
    }

    public static func loadProviderDiagnostics(config: ServerConfig) async -> [ProviderDiagnostic] {
        guard !config.providers.isEmpty else { return [] }
        guard let url = config.localURL(path: "/providers/health") else {
            return unavailableProviders(in: config)
        }

        let request = config.authorizedRequest(url: url, timeoutInterval: 35)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return unavailableProviders(in: config)
            }
            let health = try JSONCoding.decode(ProvidersHealthResponse.self, from: data)
            let entriesByName = Dictionary(uniqueKeysWithValues: health.providers.map { ($0.name, $0) })
            return config.providers.map { provider in
                ProviderDiagnostic(
                    name: provider.name,
                    state: entriesByName[provider.name]?.reachable == true ? .healthy : .unhealthy
                )
            }
        } catch {
            return unavailableProviders(in: config)
        }
    }

    public static func loadModelCounts(config: ServerConfig) async -> ModelCounts {
        async let local = loadLocalModelCount(config: config)
        async let remote = loadRemoteModelCount(config: config)
        return await ModelCounts(local: local, remote: remote)
    }

    public static func loadMCPDiagnostics(
        config: ServerConfig,
        connect: Bool = false
    ) async -> [MCPServerDiagnostic] {
        let servers = config.mcpServers.filter(\.enabled)
        guard !servers.isEmpty else { return [] }
        if connect {
            return await loadConnectedMCPDiagnostics(config: config, servers: servers)
        }
        return await loadCachedMCPDiagnostics(config: config, servers: servers)
    }

    public static func loadCacheStats(config: ServerConfig) async -> PrefixCacheStats {
        guard let url = config.localURL(path: "/v1/diagnostics/cache") else { return PrefixCacheStats() }
        let request = config.authorizedRequest(url: url, timeoutInterval: 3)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return PrefixCacheStats() }
            return try JSONCoding.decode(PrefixCacheStats.self, from: data)
        } catch {
            return PrefixCacheStats()
        }
    }

    public static func loadModelsDiagnostics(config: ServerConfig) async -> ModelsDiagnostics? {
        await loadDiagnostics(config: config, path: "/v1/diagnostics/models")
    }

    public static func aggregateProviderState(_ diagnostics: [ProviderDiagnostic]) -> ServiceIndicatorState {
        if diagnostics.isEmpty {
            return .unavailable
        }
        if diagnostics.allSatisfy({ $0.state == .healthy }) {
            return .healthy
        }
        if diagnostics.contains(where: { $0.state == .healthy }) {
            return .degraded
        }
        return .unhealthy
    }

    private static func unavailableDiagnostics(for config: ServerConfig) -> RuntimeDiagnostics {
        RuntimeDiagnostics(
            endpointReachable: false,
            providerState: config.providers.isEmpty ? .unavailable : .unknown,
            mcpState: config.mcpServers.contains(where: \.enabled) ? .unknown : .unavailable
        )
    }

    private static func unavailableProviders(in config: ServerConfig) -> [ProviderDiagnostic] {
        config.providers.map { ProviderDiagnostic(name: $0.name, state: .unhealthy) }
    }

    private static func loadLocalModelCount(config: ServerConfig) async -> Int {
        if let url = config.localURL(path: "/models/local/health") {
            let request = config.authorizedRequest(url: url, timeoutInterval: 5)
            if
                let (data, response) = try? await URLSession.shared.data(for: request),
                (response as? HTTPURLResponse)?.statusCode == 200,
                let health = try? JSONCoding.decode(LocalModelsHealthResponse.self, from: data)
            {
                return health.modelCount
            }
        }
        return await Task.detached {
            LocalModelListing().countModels(at: config.modelsDirectory)
        }.value
    }

    private static func loadRemoteModelCount(config: ServerConfig) async -> Int {
        guard config.providers.contains(where: \.enabled) else { return 0 }
        guard let url = config.localURL(path: "/models/remote/health") else { return 0 }
        let request = config.authorizedRequest(url: url, timeoutInterval: 10)
        guard
            let (data, response) = try? await URLSession.shared.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200,
            let health = try? JSONCoding.decode(RemoteModelsHealthResponse.self, from: data) else
        {
            return 0
        }
        return health.modelCount
    }

    private static func loadConnectedMCPDiagnostics(
        config: ServerConfig,
        servers: [MCPServerConfig]
    ) async -> [MCPServerDiagnostic] {
        guard let url = config.localURL(path: "/mcp/tools") else {
            return disconnectedDiagnostics(for: servers)
        }
        let request = config.authorizedRequest(url: url, timeoutInterval: 60)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return await loadCachedMCPDiagnostics(config: config, servers: servers)
            }
            let toolsResponse = try JSONCoding.decode(MCPToolsResponse.self, from: data)
            let summariesByName = Dictionary(uniqueKeysWithValues: toolsResponse.servers.map { ($0.name, $0) })
            return servers.map { server in
                summariesByName[server.name].map(MCPServerDiagnostic.init(summary:))
                    ?? MCPServerDiagnostic(name: server.name, connected: false, toolCount: 0)
            }
        } catch {
            return await loadCachedMCPDiagnostics(config: config, servers: servers)
        }
    }

    private static func loadCachedMCPDiagnostics(
        config: ServerConfig,
        servers: [MCPServerConfig]
    ) async -> [MCPServerDiagnostic] {
        await withTaskGroup(of: MCPServerDiagnostic.self) { group in
            for server in servers {
                group.addTask {
                    guard let url = config.localURL(path: "/mcp/servers/\(server.name)/health") else {
                        return MCPServerDiagnostic(name: server.name, connected: false, toolCount: 0)
                    }
                    let request = config.authorizedRequest(url: url, timeoutInterval: 4)
                    do {
                        let (data, response) = try await URLSession.shared.data(for: request)
                        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                            return MCPServerDiagnostic(name: server.name, connected: false, toolCount: 0)
                        }
                        let summary = try JSONCoding.decode(MCPServerSummary.self, from: data)
                        return MCPServerDiagnostic(summary: summary)
                    } catch {
                        return MCPServerDiagnostic(name: server.name, connected: false, toolCount: 0)
                    }
                }
            }
            var results: [MCPServerDiagnostic] = []
            for await result in group {
                results.append(result)
            }
            let order = Dictionary(uniqueKeysWithValues: servers.enumerated().map {
                ($0.element.name, $0.offset)
            })
            return results.sorted { (order[$0.name] ?? 0) < (order[$1.name] ?? 0) }
        }
    }

    private static func disconnectedDiagnostics(for servers: [MCPServerConfig]) -> [MCPServerDiagnostic] {
        servers.map { MCPServerDiagnostic(name: $0.name, connected: false, toolCount: 0) }
    }

    private static func loadLocalRuntimeDiagnostics(config: ServerConfig) async -> LocalRuntimeDiagnostics? {
        await loadDiagnostics(config: config, path: "/v1/diagnostics/runtime")
    }

    private static func loadMemoryDiagnostics(config: ServerConfig) async -> MemoryDiagnostics? {
        await loadDiagnostics(config: config, path: "/v1/diagnostics/memory")
    }

    private static func loadBenchmarkDiagnostics(config: ServerConfig) async -> BenchmarkDiagnostics {
        await loadDiagnostics(config: config, path: "/v1/diagnostics/benchmarks")
            ?? .init(status: .unavailable, message: "Benchmark diagnostics endpoint is unavailable.")
    }

    private static func loadDiagnostics<T: Decodable>(config: ServerConfig, path: String) async -> T? {
        guard let url = config.localURL(path: path) else { return nil }
        let request = config.authorizedRequest(url: url, timeoutInterval: 3)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try JSONCoding.decode(T.self, from: data)
        } catch {
            return nil
        }
    }
}
