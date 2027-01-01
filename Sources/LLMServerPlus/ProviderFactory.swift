import Foundation
import Inference
import LLMServerModels
import Providers
import ServerCore

enum OpenAIProviderFactory {
    static let providerTypeName = "openai"
    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService {
        OpenAIProvider(
            baseURL: config.baseURL, apiKey: apiKey, headers: config.headers,
            toolResultFields: config.toolResultFields
        )
    }
}

enum GeminiProviderFactory {
    static let providerTypeName = "gemini"
    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService {
        GeminiProvider(baseURL: config.baseURL, apiKey: apiKey, headers: config.headers)
    }
}

enum AnthropicProviderFactory {
    static let providerTypeName = "anthropic"
    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService {
        AnthropicProvider(baseURL: config.baseURL, apiKey: apiKey, headers: config.headers)
    }
}

enum ProviderRegistry {
    private typealias MakeProvider = (RemoteProviderConfig, String) -> any ProviderService

    private nonisolated(unsafe) static let registry: [String: MakeProvider] = [
        OpenAIProviderFactory.providerTypeName: OpenAIProviderFactory.make,
        GeminiProviderFactory.providerTypeName: GeminiProviderFactory.make,
        AnthropicProviderFactory.providerTypeName: AnthropicProviderFactory.make
    ]

    static func make(config: RemoteProviderConfig, apiKey: String) -> any ProviderService {
        if let factory = registry[config.name] {
            return factory(config, apiKey)
        }
        return OpenAIProvider(
            baseURL: config.baseURL, apiKey: apiKey, name: config.name,
            headers: config.headers, toolResultFields: config.toolResultFields
        )
    }
}

extension CLICommandRunner {
    struct EmbeddedServerWiring {
        let config: ServerConfig
        let localService: MLXService
        let initialService: any ModelService
        let providers: [String: any ProviderService]
        let mcpService: MCPServiceManager?
        let remoteCache: RemoteModelListCache
    }

    static func makeEmbeddedServer(_ wiring: EmbeddedServerWiring) -> LLMServer {
        let configDirURL = URL(fileURLWithPath: ServerConfig.configDirectory)
        let remoteCache = wiring.remoteCache
        return LLMServer(
            config: wiring.config,
            modelService: wiring.initialService,
            mcpService: wiring.mcpService,
            localModelLister: { await wiring.localService.listModels(detail: .listing) },
            diagnosticModelLister: { await wiring.localService.listModels(detail: .full) },
            remoteModelLister: buildRemoteLister(from: wiring.providers, cache: remoteCache),
            remoteProviderLister: buildRemoteProviderLister(from: wiring.providers, cache: remoteCache),
            remoteModelCounter: buildRemoteModelCounter(from: wiring.providers, cache: remoteCache),
            modelServiceFactory: makeModelServiceFactory(),
            localModelListerFactory: makeModelListerFactory(detail: .listing),
            diagnosticModelListerFactory: makeModelListerFactory(detail: .full),
            remoteModelListerFactory: makeRemoteFactory(cache: remoteCache) { buildRemoteLister(from: $0, cache: $1) },
            remoteProviderListerFactory: makeRemoteFactory(cache: remoteCache) {
                buildRemoteProviderLister(from: $0, cache: $1)
            },
            remoteModelCounterFactory: makeRemoteFactory(cache: remoteCache) {
                buildRemoteModelCounter(from: $0, cache: $1)
            },
            mcpServiceFactory: { config in buildMCPService(from: config) },
            diskLoader: makeDiskConfigLoader(),
            logFileURL: configDirURL.appendingPathComponent("request-log.jsonl"),
            inferenceLogFileURL: configDirURL.appendingPathComponent("inference-log.jsonl")
        )
    }

    static func makeDiskConfigLoader(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> @Sendable () -> ServerConfig? {
        {
            guard var loaded = try? ServerConfig.load().get() else {
                return nil
            }
            if let envDir = environment["LLM_MODELS_DIR"], !envDir.isEmpty {
                loaded = loaded.with(modelsDirectory: (envDir as NSString).expandingTildeInPath)
            }
            return loaded
        }
    }

    private struct ReloadBundle: Sendable {
        let localService: MLXService
        let providers: [String: any ProviderService]
    }

    private static func reloadBundle(for newConfig: ServerConfig) async -> ReloadBundle {
        let build: @Sendable () async -> ReloadBundle = {
            let wiredMB = await WiredMemoryIntegration.configureWiredLimit(megabytes: newConfig.localWiredLimitMB)
            let localService = makeLocalService(config: newConfig, appliedWiredLimitMB: wiredMB)
            let providers = buildProviders(from: newConfig)
            return ReloadBundle(localService: localService, providers: providers)
        }
        guard let scope = LLMServerReloadContext.current else {
            return await build()
        }
        return await scope.value(build: build)
    }

    private static func makeModelServiceFactory() -> @Sendable (ServerConfig) async -> any ModelService {
        { newConfig in
            let bundle = await reloadBundle(for: newConfig)
            return bundle.providers.isEmpty
                ? bundle.localService
                : ModelServiceRouter(localService: bundle.localService, providers: bundle.providers)
        }
    }

    private static func makeModelListerFactory(
        detail: ModelScanDetail
    ) -> @Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]) {
        { newConfig in
            let bundle = await reloadBundle(for: newConfig)
            return { await bundle.localService.listModels(detail: detail) }
        }
    }

    private static func makeRemoteFactory<T: Sendable>(
        cache: RemoteModelListCache,
        build: @escaping @Sendable ([String: any ProviderService], RemoteModelListCache) -> T
    ) -> @Sendable (ServerConfig) async -> T {
        { newConfig in
            let bundle = await reloadBundle(for: newConfig)
            return build(bundle.providers, cache)
        }
    }

    static func makeLocalService(config: ServerConfig, appliedWiredLimitMB: Int?) -> MLXService {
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
            implicitSessionReuseFromPrefix: config.implicitSessionReuseFromPrefix,
            enablePromptLookup: config.enablePromptLookup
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
        { await cache.aggregatedModelCount(providers: providers) }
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

    static func buildMCPService(from config: ServerConfig) -> MCPServiceManager? {
        guard config.mcpEnabled else { return nil }
        let environment = ProcessInfo.processInfo.environment
        let initialSummaries: [MCPServerSummary] = if
            let raw = environment["LLMSERVERPLUS_TEST_MCP_SUMMARIES"],
            let data = raw.data(using: .utf8),
            let decoded = try? JSONCoding.decode([MCPServerSummary].self, from: data)
        {
            decoded
        } else {
            []
        }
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
}
