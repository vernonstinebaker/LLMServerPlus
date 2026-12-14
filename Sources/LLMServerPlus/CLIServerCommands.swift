import Foundation
import Inference
import LLMServerModels
import Providers
import ServerCore

extension CLICommandRunner {
    struct EmbeddedServerHandle {
        let config: ServerConfig
        let server: LLMServer
    }

    static func runServe(config: ServerConfig) async {
        do {
            let handle = try await startEmbeddedServer(config: config)
            print("LLMServerPlus running on http://localhost:\(handle.config.port)")
            print("Models directory: \(handle.config.modelsDirectory)")
            installSIGHUPHandler(
                server: handle.server,
                initialPort: handle.config.port,
                initialHost: handle.config.listenHost
            )
            while true {
                try? await Task.sleep(for: .seconds(3600))
            }
        } catch {
            print("Server error: \(error)")
        }
    }

    static func installSIGHUPHandler(
        server: LLMServer,
        initialPort: Int,
        initialHost: String
    ) {
        signal(SIGHUP, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGHUP, queue: .global())
        source.setEventHandler {
            Task {
                print("Received SIGHUP — reloading config...")
                let newConfig = loadConfig(serveOptions: ServeConfigOptions(
                    port: initialPort,
                    expose: initialHost == "0.0.0.0"
                ))
                let appliedWiredLimitMB = await WiredMemoryIntegration.configureWiredLimit(
                    megabytes: newConfig.localWiredLimitMB
                )
                let providers = buildProviders(from: newConfig)
                let localService = makeLocalService(
                    config: newConfig,
                    appliedWiredLimitMB: appliedWiredLimitMB
                )
                let service: any ModelService = providers.isEmpty
                    ? localService
                    : ModelServiceRouter(localService: localService, providers: providers)
                await server.applyReload(
                    config: newConfig,
                    mcpService: buildMCPService(from: newConfig),
                    modelService: service,
                    remoteModelLister: buildRemoteLister(from: providers),
                    remoteModelCounter: buildRemoteModelCounter(from: providers)
                )
                print("Config reloaded.")
            }
        }
        source.resume()
    }

    private struct EmbeddedServerWiring {
        let config: ServerConfig
        let initialLocalService: MLXService
        let initialService: any ModelService
        let providers: [String: any ProviderService]
        let mcpService: MCPServiceManager?
        let remoteCache: RemoteModelListCache
    }

    static func startEmbeddedServer(config: ServerConfig) async throws -> EmbeddedServerHandle {
        let appliedWiredLimitMB = await WiredMemoryIntegration.configureWiredLimit(megabytes: config.localWiredLimitMB)
        let localService = makeLocalService(config: config, appliedWiredLimitMB: appliedWiredLimitMB)
        let providers = buildProviders(from: config)
        let remoteCache = RemoteModelListCache()
        let service: any ModelService = providers.isEmpty
            ? localService
            : ModelServiceRouter(localService: localService, providers: providers)
        let mcpService = buildMCPService(from: config)

        if !providers.isEmpty {
            print("Remote providers: \(providers.keys.sorted().joined(separator: ", "))")
        }
        if let mcpService {
            try? await mcpService.startProxyServer()
        }

        let server = makeServer(EmbeddedServerWiring(
            config: config,
            initialLocalService: localService,
            initialService: service,
            providers: providers,
            mcpService: mcpService,
            remoteCache: remoteCache
        ))
        let actualPort = try await server.start()
        return EmbeddedServerHandle(config: config.with(port: actualPort), server: server)
    }

    private static func makeServer(_ wiring: EmbeddedServerWiring) -> LLMServer {
        let configDirURL = URL(fileURLWithPath: ServerConfig.configDirectory)
        let lister = makeModelListerFactory(detail: .listing)
        let diagnosticLister = makeModelListerFactory(detail: .full)
        return LLMServer(
            config: wiring.config,
            modelService: wiring.initialService,
            mcpService: wiring.mcpService,
            localModelLister: { await wiring.initialLocalService.listModels(detail: .listing) },
            diagnosticModelLister: { await wiring.initialLocalService.listModels(detail: .full) },
            remoteModelLister: buildRemoteLister(from: wiring.providers, cache: wiring.remoteCache),
            remoteProviderLister: buildRemoteProviderLister(from: wiring.providers, cache: wiring.remoteCache),
            remoteModelCounter: buildRemoteModelCounter(from: wiring.providers, cache: wiring.remoteCache),
            modelServiceFactory: makeModelServiceFactory(),
            localModelListerFactory: lister,
            diagnosticModelListerFactory: diagnosticLister,
            remoteModelListerFactory: makeRemoteListFactory(cache: wiring.remoteCache),
            remoteProviderListerFactory: makeRemoteProviderFactory(cache: wiring.remoteCache),
            remoteModelCounterFactory: makeRemoteCountFactory(cache: wiring.remoteCache),
            mcpServiceFactory: { config in buildMCPService(from: config) },
            logFileURL: configDirURL.appendingPathComponent("request-log.jsonl"),
            inferenceLogFileURL: configDirURL.appendingPathComponent("inference-log.jsonl")
        )
    }

    private static func makeModelServiceFactory() -> @Sendable (ServerConfig) async -> any ModelService {
        { newConfig in
            let wiredMB = await WiredMemoryIntegration.configureWiredLimit(megabytes: newConfig.localWiredLimitMB)
            let newLocal = makeLocalService(config: newConfig, appliedWiredLimitMB: wiredMB)
            let newProviders = buildProviders(from: newConfig)
            return newProviders.isEmpty
                ? newLocal
                : ModelServiceRouter(localService: newLocal, providers: newProviders)
        }
    }

    private static func makeModelListerFactory(
        detail: ModelScanDetail
    ) -> @Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]) {
        { newConfig in
            let wiredMB = WiredMemoryIntegration.limitBytes(forMegabytes: newConfig.localWiredLimitMB) == nil
                ? nil
                : newConfig.localWiredLimitMB
            let newLocal = makeLocalService(config: newConfig, appliedWiredLimitMB: wiredMB)
            return { await newLocal.listModels(detail: detail) }
        }
    }

    private static func makeRemoteListFactory(
        cache: RemoteModelListCache
    ) -> @Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]) {
        { newConfig in
            buildRemoteLister(from: buildProviders(from: newConfig), cache: cache)
        }
    }

    private static func makeRemoteProviderFactory(
        cache: RemoteModelListCache
    ) -> @Sendable (ServerConfig) async -> (@Sendable (String) async -> [ModelInfo]) {
        { newConfig in
            buildRemoteProviderLister(from: buildProviders(from: newConfig), cache: cache)
        }
    }

    private static func makeRemoteCountFactory(
        cache: RemoteModelListCache
    ) -> @Sendable (ServerConfig) async -> (@Sendable () async -> Int) {
        { newConfig in
            buildRemoteModelCounter(from: buildProviders(from: newConfig), cache: cache)
        }
    }

    private static func makeLocalService(
        config: ServerConfig,
        appliedWiredLimitMB: Int?
    ) -> MLXService {
        MLXService(
            modelsDirectory: config.modelsDirectory,
            maxConcurrentInferenceSlots: config.maxConcurrentInferenceSlots,
            enableCompiledBatchDecodeMultiSlot: config.enableCompiledBatchDecodeMultiSlot,
            maxInferenceQueueDepth: config.maxInferenceQueueDepth,
            idleTimeoutSeconds: config.modelIdleTimeoutSeconds,
            maxCachedModels: config.maxCachedModels,
            kvCachePolicy: config.kvCachePolicy,
            localTopP: config.localTopP,
            localKVBits: config.localKVBits,
            localKVGroupSize: config.localKVGroupSize,
            localQuantizedKVStart: config.localQuantizedKVStart,
            localMaxKVSize: config.localMaxKVSize,
            localPrefillStepSize: config.localPrefillStepSize,
            localStreamMode: config.localStreamMode,
            runtimeProfile: config.runtimeProfile,
            speculativeDecodingProfile: config.speculativeDecodingProfile,
            speculativeBlockSize: config.speculativeBlockSize,
            draftModelPaths: config.draftModelPaths,
            prefixCachePolicy: PrefixCachePolicy(config: config),
            appliedWiredLimitMB: appliedWiredLimitMB,
            distributedInference: config.distributedInference,
            maxPromptTokens: config.maxPromptTokens,
            maxQueueWaitMs: config.maxQueueWaitMs,
            maxCarriedSessions: config.maxCarriedSessions,
            implicitSessionReuseFromUser: config.implicitSessionReuseFromUser,
            implicitSessionReuseFromPrefix: config.implicitSessionReuseFromPrefix
        )
    }

    static func buildRemoteLister(
        from providers: [String: any ProviderService],
        cache: RemoteModelListCache = RemoteModelListCache()
    ) -> @Sendable () async -> [ModelInfo] {
        {
            await withTaskGroup(of: [ModelInfo].self) { group in
                for (name, provider) in providers {
                    group.addTask { await cache.models(providerName: name, provider: provider) }
                }
                var all: [ModelInfo] = []
                for await models in group {
                    all.append(contentsOf: models)
                }
                return all.sorted { $0.id < $1.id }
            }
        }
    }

    static func buildRemoteModelCounter(
        from providers: [String: any ProviderService],
        cache: RemoteModelListCache = RemoteModelListCache()
    ) -> @Sendable () async -> Int {
        {
            await cache.aggregatedModelCount(providers: providers)
        }
    }

    static func buildRemoteProviderLister(
        from providers: [String: any ProviderService],
        cache: RemoteModelListCache
    ) -> @Sendable (String) async -> [ModelInfo] {
        { name in
            guard let provider = providers[name] else { return [] }
            return await cache.models(providerName: name, provider: provider)
        }
    }

    static func buildProviders(from config: ServerConfig) -> [String: any ProviderService] {
        var result: [String: any ProviderService] = [:]
        for providerConfig in config.providers where providerConfig.enabled {
            guard let apiKey = providerConfig.resolvedAPIKey(), !apiKey.isEmpty else {
                print("Warning: No API key configured for provider '\(providerConfig.name)', skipping")
                continue
            }
            result[providerConfig.name] = ProviderRegistry.make(config: providerConfig, apiKey: apiKey)
        }
        return result
    }

    private static func buildMCPService(from config: ServerConfig) -> MCPServiceManager? {
        guard config.mcpEnabled else { return nil }
        let initialSummaries = loadTestMCPSummaries()
        if initialSummaries.isEmpty {
            return MCPServiceManager(
                configuredServers: config.mcpServers,
                mcpAllowedHosts: config.effectiveMCPAllowedHosts
            )
        }
        return MCPServiceManager(
            configuredServers: config.mcpServers,
            initialSummaries: initialSummaries,
            mcpAllowedHosts: config.effectiveMCPAllowedHosts
        )
    }

    private static func loadTestMCPSummaries() -> [MCPServerSummary] {
        let environment = ProcessInfo.processInfo.environment
        guard
            let raw = environment["LLMSERVERPLUS_TEST_MCP_SUMMARIES"],
            let data = raw.data(using: .utf8),
            let summaries = try? JSONCoding.decode([MCPServerSummary].self, from: data) else
        {
            return []
        }
        return summaries
    }

    static func showStatus() async {
        let config = loadConfig()
        let host = config.localHost
        if await managementRequest(host: host, port: config.port, path: "/health", method: "GET") {
            print("Status: running")
            print("  Host: \(host)")
            print("  Port: \(config.port)")
        } else {
            print("Status: stopped")
        }
    }

    static func stopServer() async {
        let config = loadConfig()
        if await managementRequest(host: config.localHost, port: config.port, path: "/v1/shutdown", method: "POST") {
            print("Server stopped.")
        } else {
            print("Server is not running.")
        }
    }

    static func reloadServer() async {
        let config = loadConfig()
        if await managementRequest(host: config.localHost, port: config.port, path: "/v1/reload", method: "POST") {
            print("Config reloaded.")
        } else {
            print("Server is not running.")
        }
    }

    /// Management calls carry `Authorization: Bearer <authToken>` when the
    /// loaded config sets one, so the CLI works with `trustLoopback: false`.
    @discardableResult
    private static func managementRequest(
        host: String,
        port: Int,
        path: String,
        method: String
    ) async -> Bool {
        guard let url = URL(string: "http://\(host):\(port)\(path)") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = method
        let config = loadConfig()
        if let token = config.authToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        guard let code = (response as? HTTPURLResponse)?.statusCode else { return false }
        return (200 ..< 300).contains(code)
    }
}
