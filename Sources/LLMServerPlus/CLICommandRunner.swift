import Foundation
import Inference
import LLMServerCLI
import LLMServerModels
import Providers
import ServerCore

enum CLICommandRunner {
    struct EmbeddedServerHandle {
        let config: ServerConfig
        let server: LLMServer
    }

    // swiftlint:disable:next cyclomatic_complexity
    static func run() async {
        let command = CLI.parse(CommandLine.arguments)

        switch command {
        case .help:
            print(CLI.helpText)

        case let .serve(port, modelsDir, expose, maxConcurrentSlots, maxQueueDepth, wiredLimitMB):
            let config = loadConfig(
                port: port,
                modelsDir: modelsDir,
                expose: expose,
                maxConcurrentSlots: maxConcurrentSlots,
                maxQueueDepth: maxQueueDepth,
                wiredLimitMB: wiredLimitMB
            )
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

        case let .list(modelsDir, validate):
            let config = loadConfig(port: nil, modelsDir: modelsDir)
            let discovery = ModelDiscovery()
            let detail: ModelScanDetail = validate ? .full : .listing
            let models = discovery.scanModels(at: config.modelsDirectory, detail: detail)
            if models.isEmpty {
                print("No models found in \(config.modelsDirectory)")
            } else {
                print("Available models (\(models.count)):")
                for model in models {
                    let sizeMB = Double(model.sizeBytes) / (1024 * 1024)
                    var line = "  \(model.id) (\(String(format: "%.0f", sizeMB)) MB)"
                    if let reason = model.capabilities.unsupportedReason {
                        line += " [unsupported: \(reason)]"
                    }
                    print(line)
                }
            }

        case let .stress(modelsDir, models, cooldownSeconds):
            let config = loadConfig(port: nil, modelsDir: modelsDir)
            await runStress(models: models, config: config, cooldownSeconds: cooldownSeconds)

        case .providers:
            listProviders()

        case let .providerAdd(name, url, key):
            addProvider(name: name, url: url, key: key)

        case let .providerRemove(name):
            removeProvider(name: name)

        case let .providerTest(name):
            await testProvider(name: name)

        case .mcpServers:
            listMCPServers()

        case let .mcpAddStdio(name, command, args, env):
            addMCPStdioServer(name: name, command: command, args: args, env: env)

        case let .mcpAddHTTP(name, url, headers):
            addMCPHTTPServer(name: name, url: url, headers: headers)

        case let .mcpRemove(name):
            removeMCPServer(name: name)

        case .status:
            await showStatus()

        case .reload:
            await reloadServer()

        case .stop:
            await stopServer()

        case .mcpBridge:
            do {
                let config = loadConfig(port: nil, modelsDir: nil)
                try await MCPBridgeCommand.run(config: config)
            } catch {
                print("Bridge error: \(error)")
            }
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
                let newConfig = loadConfig(port: initialPort, modelsDir: nil, expose: initialHost == "0.0.0.0")
                let appliedWiredLimitMB = await WiredMemoryIntegration.configureWiredLimit(
                    megabytes: newConfig.localWiredLimitMB
                )
                let providers = buildProviders(from: newConfig)
                let localService = MLXService(
                    modelsDirectory: newConfig.modelsDirectory,
                    maxConcurrentInferenceSlots: newConfig.maxConcurrentInferenceSlots,
                    enableCompiledBatchDecodeMultiSlot: newConfig.enableCompiledBatchDecodeMultiSlot,
                    maxInferenceQueueDepth: newConfig.maxInferenceQueueDepth,
                    idleTimeoutSeconds: newConfig.modelIdleTimeoutSeconds,
                    maxCachedModels: newConfig.maxCachedModels,
                    kvCachePolicy: newConfig.kvCachePolicy,
                    localTopP: newConfig.localTopP,
                    localKVBits: newConfig.localKVBits,
                    localKVGroupSize: newConfig.localKVGroupSize,
                    localQuantizedKVStart: newConfig.localQuantizedKVStart,
                    localMaxKVSize: newConfig.localMaxKVSize,
                    localPrefillStepSize: newConfig.localPrefillStepSize,
                    localStreamMode: newConfig.localStreamMode,
                    runtimeProfile: newConfig.runtimeProfile,
                    speculativeDecodingProfile: newConfig.speculativeDecodingProfile,
                    speculativeBlockSize: newConfig.speculativeBlockSize,
                    draftModelPaths: newConfig.draftModelPaths,
                    prefixCachePolicy: PrefixCachePolicy(config: newConfig),
                    appliedWiredLimitMB: appliedWiredLimitMB,
                    distributedInference: newConfig.distributedInference,
                    maxPromptTokens: newConfig.maxPromptTokens,
                    maxQueueWaitMs: newConfig.maxQueueWaitMs,
                    maxCarriedSessions: newConfig.maxCarriedSessions,
                    implicitSessionReuseFromUser: newConfig.implicitSessionReuseFromUser,
                    implicitSessionReuseFromPrefix: newConfig.implicitSessionReuseFromPrefix
                )
                let service: any ModelService = providers.isEmpty
                    ? localService
                    : ModelServiceRouter(localService: localService, providers: providers)
                let mcpService = buildMCPService(from: newConfig)
                await server.applyReload(
                    config: newConfig,
                    mcpService: mcpService,
                    modelService: service,
                    remoteModelLister: buildRemoteLister(from: providers),
                    remoteModelCounter: buildRemoteModelCounter(from: providers)
                )
                print("Config reloaded.")
            }
        }
        source.resume()
    }

    static func loadConfig(
        port: Int?,
        modelsDir: String?,
        expose: Bool = false,
        maxConcurrentSlots: Int? = nil,
        maxQueueDepth: Int? = nil,
        wiredLimitMB: Int? = nil
    ) -> ServerConfig {
        var config: ServerConfig
        switch ServerConfig.load() {
        case let .success(c): config = c
        case let .failure(error):
            print("Warning: Could not load config: \(error)")
            config = ServerConfig()
        }
        if let envModelsDirectory = ProcessInfo.processInfo.environment["LLM_MODELS_DIR"], !envModelsDirectory.isEmpty {
            config = config.with(modelsDirectory: (envModelsDirectory as NSString).expandingTildeInPath)
        }
        if let port {
            config = config.with(port: port)
        }
        if let modelsDir {
            config = config.with(modelsDirectory: modelsDir)
        }
        if expose {
            config = config.with(listenHost: "0.0.0.0")
        }
        if let slots = maxConcurrentSlots {
            config = config.with(maxConcurrentInferenceSlots: slots)
        }
        if let depth = maxQueueDepth {
            config = config.with(maxInferenceQueueDepth: depth)
        }
        if let wired = wiredLimitMB {
            config = config.with(localWiredLimitMB: wired)
        }
        return config
    }

    static func startEmbeddedServer(config: ServerConfig) async throws -> EmbeddedServerHandle {
        let appliedWiredLimitMB = await WiredMemoryIntegration.configureWiredLimit(megabytes: config.localWiredLimitMB)
        let localService = MLXService(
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
        let providers = buildProviders(from: config)
        let remoteModelCache = RemoteModelListCache()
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

        let modelServiceFactory: @Sendable (ServerConfig) async -> any ModelService = { newConfig in
            let appliedWiredLimitMB = await WiredMemoryIntegration.configureWiredLimit(
                megabytes: newConfig.localWiredLimitMB
            )
            let newLocalService = MLXService(
                modelsDirectory: newConfig.modelsDirectory,
                maxConcurrentInferenceSlots: newConfig.maxConcurrentInferenceSlots,
                enableCompiledBatchDecodeMultiSlot: newConfig.enableCompiledBatchDecodeMultiSlot,
                maxInferenceQueueDepth: newConfig.maxInferenceQueueDepth,
                idleTimeoutSeconds: newConfig.modelIdleTimeoutSeconds,
                maxCachedModels: newConfig.maxCachedModels,
                kvCachePolicy: newConfig.kvCachePolicy,
                localTopP: newConfig.localTopP,
                localKVBits: newConfig.localKVBits,
                localKVGroupSize: newConfig.localKVGroupSize,
                localQuantizedKVStart: newConfig.localQuantizedKVStart,
                localMaxKVSize: newConfig.localMaxKVSize,
                localPrefillStepSize: newConfig.localPrefillStepSize,
                localStreamMode: newConfig.localStreamMode,
                runtimeProfile: newConfig.runtimeProfile,
                speculativeDecodingProfile: newConfig.speculativeDecodingProfile,
                speculativeBlockSize: newConfig.speculativeBlockSize,
                draftModelPaths: newConfig.draftModelPaths,
                prefixCachePolicy: PrefixCachePolicy(config: newConfig),
                appliedWiredLimitMB: appliedWiredLimitMB,
                distributedInference: newConfig.distributedInference,
                maxPromptTokens: newConfig.maxPromptTokens,
                maxQueueWaitMs: newConfig.maxQueueWaitMs,
                maxCarriedSessions: newConfig.maxCarriedSessions,
                implicitSessionReuseFromUser: newConfig.implicitSessionReuseFromUser,
                implicitSessionReuseFromPrefix: newConfig.implicitSessionReuseFromPrefix
            )
            let newProviders = buildProviders(from: newConfig)
            return newProviders.isEmpty
                ? newLocalService
                : ModelServiceRouter(localService: newLocalService, providers: newProviders)
        }

        let makeLocalService: @Sendable (ServerConfig) -> MLXService = { newConfig in
            MLXService(
                modelsDirectory: newConfig.modelsDirectory,
                maxConcurrentInferenceSlots: newConfig.maxConcurrentInferenceSlots,
                enableCompiledBatchDecodeMultiSlot: newConfig.enableCompiledBatchDecodeMultiSlot,
                maxInferenceQueueDepth: newConfig.maxInferenceQueueDepth,
                idleTimeoutSeconds: newConfig.modelIdleTimeoutSeconds,
                maxCachedModels: newConfig.maxCachedModels,
                kvCachePolicy: newConfig.kvCachePolicy,
                localTopP: newConfig.localTopP,
                localKVBits: newConfig.localKVBits,
                localKVGroupSize: newConfig.localKVGroupSize,
                localQuantizedKVStart: newConfig.localQuantizedKVStart,
                localMaxKVSize: newConfig.localMaxKVSize,
                localPrefillStepSize: newConfig.localPrefillStepSize,
                localStreamMode: newConfig.localStreamMode,
                runtimeProfile: newConfig.runtimeProfile,
                speculativeDecodingProfile: newConfig.speculativeDecodingProfile,
                speculativeBlockSize: newConfig.speculativeBlockSize,
                draftModelPaths: newConfig.draftModelPaths,
                prefixCachePolicy: PrefixCachePolicy(config: newConfig),
                appliedWiredLimitMB: WiredMemoryIntegration
                    .limitBytes(forMegabytes: newConfig.localWiredLimitMB) == nil
                    ? nil
                    : newConfig.localWiredLimitMB,
                distributedInference: newConfig.distributedInference,
                maxPromptTokens: newConfig.maxPromptTokens,
                maxQueueWaitMs: newConfig.maxQueueWaitMs,
                maxCarriedSessions: newConfig.maxCarriedSessions,
                implicitSessionReuseFromUser: newConfig.implicitSessionReuseFromUser,
                implicitSessionReuseFromPrefix: newConfig.implicitSessionReuseFromPrefix
            )
        }

        let localModelListerFactory: @Sendable (ServerConfig) async
            -> (@Sendable () async -> [ModelInfo]) = { newConfig in
                let newLocalService = makeLocalService(newConfig)
                return { await newLocalService.listModels(detail: .listing) }
            }

        let diagnosticModelListerFactory: @Sendable (ServerConfig) async
            -> (@Sendable () async -> [ModelInfo]) = { newConfig in
                let newLocalService = makeLocalService(newConfig)
                return { await newLocalService.listModels(detail: .full) }
            }

        let remoteModelListerFactory: @Sendable (ServerConfig) async
            -> (@Sendable () async -> [ModelInfo]) = { newConfig in
                let newProviders = buildProviders(from: newConfig)
                return buildRemoteLister(from: newProviders, cache: remoteModelCache)
            }

        let remoteProviderListerFactory: @Sendable (ServerConfig) async
            -> (@Sendable (String) async -> [ModelInfo]) = { newConfig in
                let newProviders = buildProviders(from: newConfig)
                return buildRemoteProviderLister(from: newProviders, cache: remoteModelCache)
            }

        let remoteModelCounterFactory: @Sendable (ServerConfig) async
            -> (@Sendable () async -> Int) = { newConfig in
                let newProviders = buildProviders(from: newConfig)
                return buildRemoteModelCounter(from: newProviders, cache: remoteModelCache)
            }

        let server = LLMServer(
            config: config,
            modelService: service,
            mcpService: mcpService,
            localModelLister: { await localService.listModels(detail: .listing) },
            diagnosticModelLister: { await localService.listModels(detail: .full) },
            remoteModelLister: buildRemoteLister(from: providers, cache: remoteModelCache),
            remoteProviderLister: buildRemoteProviderLister(from: providers, cache: remoteModelCache),
            remoteModelCounter: buildRemoteModelCounter(from: providers, cache: remoteModelCache),
            modelServiceFactory: modelServiceFactory,
            localModelListerFactory: localModelListerFactory,
            diagnosticModelListerFactory: diagnosticModelListerFactory,
            remoteModelListerFactory: remoteModelListerFactory,
            remoteProviderListerFactory: remoteProviderListerFactory,
            remoteModelCounterFactory: remoteModelCounterFactory,
            mcpServiceFactory: { config in
                buildMCPService(from: config)
            },
            logFileURL: URL(fileURLWithPath: ServerConfig.configDirectory)
                .appendingPathComponent("request-log.jsonl"),
            inferenceLogFileURL: URL(fileURLWithPath: ServerConfig.configDirectory)
                .appendingPathComponent("inference-log.jsonl")
        )
        let actualPort = try await server.start()
        return EmbeddedServerHandle(
            config: config.with(port: actualPort),
            server: server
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
        let config = loadConfig(port: nil, modelsDir: nil)
        let host = config.localHost
        let running = await getEndpoint(host: host, port: config.port, path: "/health")
        if running {
            print("Status: running")
            print("  Host: \(host)")
            print("  Port: \(config.port)")
        } else {
            print("Status: stopped")
        }
    }

    static func stopServer() async {
        let config = loadConfig(port: nil, modelsDir: nil)
        let host = config.localHost
        if await postManagementEndpoint(host: host, port: config.port, path: "/v1/shutdown") {
            print("Server stopped.")
        } else {
            print("Server is not running.")
        }
    }

    static func reloadServer() async {
        let config = loadConfig(port: nil, modelsDir: nil)
        let host = config.localHost
        if await postManagementEndpoint(host: host, port: config.port, path: "/v1/reload") {
            print("Config reloaded.")
        } else {
            print("Server is not running.")
        }
    }

    @discardableResult
    private static func getEndpoint(host: String, port: Int, path: String) async -> Bool {
        await managementRequest(
            host: host,
            port: port,
            path: path,
            method: "GET",
            success: { (200 ..< 300).contains($0) }
        )
    }

    @discardableResult
    private static func postManagementEndpoint(host: String, port: Int, path: String) async -> Bool {
        await managementRequest(
            host: host,
            port: port,
            path: path,
            method: "POST",
            success: { (200 ..< 300).contains($0) }
        )
    }

    /// Management calls carry `Authorization: Bearer <authToken>` when the
    /// loaded config sets one, so the CLI works with `trustLoopback: false`.
    private static func managementRequest(
        host: String,
        port: Int,
        path: String,
        method: String,
        success: (Int) -> Bool
    ) async -> Bool {
        guard let url = URL(string: "http://\(host):\(port)\(path)") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = method
        let config = loadConfig(port: nil, modelsDir: nil)
        if let token = config.authToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        if let code = (response as? HTTPURLResponse)?.statusCode {
            return success(code)
        }
        return false
    }
}
