import Foundation
import LLMServerModels

public extension ServerAPIClient {
    static func loadProviderDiagnostics(config: ServerConfig) async -> [ProviderDiagnostic] {
        guard !config.providers.isEmpty else { return [] }
        let fallback = config.providers.map { ProviderDiagnostic(name: $0.name, state: .unhealthy) }
        guard let url = config.localURL(path: "/providers/health") else { return fallback }

        let request = config.authorizedRequest(url: url, timeoutInterval: 35)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return fallback }
            let health = try JSONCoding.decode(ProvidersHealthResponse.self, from: data)
            let entriesByName = Dictionary(uniqueKeysWithValues: health.providers.map { ($0.name, $0) })
            return config.providers.map { provider in
                ProviderDiagnostic(
                    name: provider.name,
                    state: entriesByName[provider.name]?.reachable == true ? .healthy : .unhealthy
                )
            }
        } catch {
            return fallback
        }
    }

    static func loadModelCounts(config: ServerConfig) async -> ModelCounts {
        async let local = loadLocalModelCount(config: config)
        async let remote = loadRemoteModelCount(config: config)
        return await ModelCounts(local: local, remote: remote)
    }

    static func loadMCPDiagnostics(config: ServerConfig, connect: Bool = false) async -> [MCPServerDiagnostic] {
        let servers = config.mcpServers.filter(\.enabled)
        guard !servers.isEmpty else { return [] }
        if connect {
            return await loadConnectedMCPDiagnostics(config: config, servers: servers)
        }
        return await loadCachedMCPDiagnostics(config: config, servers: servers)
    }

    static func loadCacheStats(config: ServerConfig) async -> PrefixCacheStats {
        await loadDiagnostics(config: config, path: "/v1/diagnostics/cache") ?? PrefixCacheStats()
    }

    static func loadModelsDiagnostics(config: ServerConfig) async -> ModelsDiagnostics? {
        await loadDiagnostics(config: config, path: "/v1/diagnostics/models")
    }

    static func aggregateProviderState(_ diagnostics: [ProviderDiagnostic]) -> ServiceIndicatorState {
        if diagnostics.isEmpty { return .unavailable }
        if diagnostics.allSatisfy({ $0.state == .healthy }) { return .healthy }
        if diagnostics.contains(where: { $0.state == .healthy }) { return .degraded }
        return .unhealthy
    }

    internal static func loadBenchmarkDiagnostics(config: ServerConfig) async -> BenchmarkDiagnostics {
        await loadDiagnostics(config: config, path: "/v1/diagnostics/benchmarks")
            ?? .init(status: .unavailable, message: "Benchmark diagnostics endpoint is unavailable.")
    }

    internal static func loadDiagnostics<T: Decodable>(config: ServerConfig, path: String) async -> T? {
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
        return await Task.detached { LocalModelListing().countModels(at: config.modelsDirectory) }.value
    }

    private static func loadRemoteModelCount(config: ServerConfig) async -> Int {
        guard
            config.providers.contains(where: \.enabled),
            let url = config.localURL(path: "/models/remote/health") else { return 0 }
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
            return servers.map { MCPServerDiagnostic(name: $0.name, connected: false, toolCount: 0) }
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
                    await fetchSingleMCPServerHealth(config: config, server: server)
                }
            }
            var results: [MCPServerDiagnostic] = []
            for await result in group {
                results.append(result)
            }
            let order = Dictionary(uniqueKeysWithValues: servers.enumerated().map { ($0.element.name, $0.offset) })
            return results.sorted { (order[$0.name] ?? 0) < (order[$1.name] ?? 0) }
        }
    }

    private static func fetchSingleMCPServerHealth(
        config: ServerConfig,
        server: MCPServerConfig
    ) async -> MCPServerDiagnostic {
        let fallback = MCPServerDiagnostic(name: server.name, connected: false, toolCount: 0)
        guard let url = config.localURL(path: "/mcp/servers/\(server.name)/health") else { return fallback }
        let request = config.authorizedRequest(url: url, timeoutInterval: 4)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return fallback }
            return try MCPServerDiagnostic(summary: JSONCoding.decode(MCPServerSummary.self, from: data))
        } catch {
            return fallback
        }
    }
}
