import Foundation

public extension ServerConfig {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        try decodeNetworkAndServiceFields(from: container)
        try decodeCacheAndInferenceFields(from: container)
        clampInvariants()
    }

    private mutating func decodeNetworkAndServiceFields(from c: KeyedDecodingContainer<CodingKeys>) throws {
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? port
        modelsDirectory = try c.decodeIfPresent(String.self, forKey: .modelsDirectory) ?? modelsDirectory
        authToken = try c.decodeIfPresent(String.self, forKey: .authToken)
        allowedOrigins = try c.decodeIfPresent([String].self, forKey: .allowedOrigins) ?? allowedOrigins
        trustLoopback = try c.decodeIfPresent(Bool.self, forKey: .trustLoopback) ?? trustLoopback
        listenHost = try c.decodeIfPresent(String.self, forKey: .listenHost) ?? listenHost
        mcpEnabled = try c.decodeIfPresent(Bool.self, forKey: .mcpEnabled) ?? mcpEnabled
        mcpAllowedHosts = try c.decodeIfPresent([String].self, forKey: .mcpAllowedHosts)
        mcpServers = try c.decodeIfPresent([MCPServerConfig].self, forKey: .mcpServers) ?? mcpServers
        providers = try c.decodeIfPresent([RemoteProviderConfig].self, forKey: .providers) ?? providers
        logLevel = try c.decodeIfPresent(LogLevel.self, forKey: .logLevel) ?? logLevel
        modelIdleTimeoutSeconds = try c
            .decodeIfPresent(Int.self, forKey: .modelIdleTimeoutSeconds) ?? modelIdleTimeoutSeconds
        maxCachedModels = try c.decodeIfPresent(Int.self, forKey: .maxCachedModels) ?? maxCachedModels
        maxConcurrentInferenceSlots = try c
            .decodeIfPresent(Int.self, forKey: .maxConcurrentInferenceSlots) ?? maxConcurrentInferenceSlots
        maxInferenceQueueDepth = try c
            .decodeIfPresent(Int.self, forKey: .maxInferenceQueueDepth) ?? maxInferenceQueueDepth
        maxBodySizeBytes = try c.decodeIfPresent(Int.self, forKey: .maxBodySizeBytes) ?? maxBodySizeBytes
    }

    private mutating func decodeCacheAndInferenceFields(from c: KeyedDecodingContainer<CodingKeys>) throws {
        maxPrefixCachesPerModel = try c
            .decodeIfPresent(Int.self, forKey: .maxPrefixCachesPerModel) ?? maxPrefixCachesPerModel
        maxPrefixKeyTokens = try c
            .decodeIfPresent(Int.self, forKey: .maxPrefixKeyTokens) ?? maxPrefixKeyTokens
        implicitSessionReuseFromUser = try c
            .decodeIfPresent(Bool.self, forKey: .implicitSessionReuseFromUser) ?? implicitSessionReuseFromUser
        implicitSessionReuseFromPrefix = try c
            .decodeIfPresent(Bool.self, forKey: .implicitSessionReuseFromPrefix) ?? implicitSessionReuseFromPrefix
        maxCarriedSessions = try c.decodeIfPresent(Int.self, forKey: .maxCarriedSessions) ?? maxCarriedSessions
        enableDiskCache = try c.decodeIfPresent(Bool.self, forKey: .enableDiskCache) ?? enableDiskCache
        diskCacheDirectory = try c.decodeIfPresent(String.self, forKey: .diskCacheDirectory)
        diskCacheMaxGB = try c.decodeIfPresent(Float.self, forKey: .diskCacheMaxGB) ?? diskCacheMaxGB
        kvCachePolicy = try c.decodeIfPresent(KVCachePolicy.self, forKey: .kvCachePolicy) ?? kvCachePolicy
        localTopP = try c.decodeIfPresent(Float.self, forKey: .localTopP)
        localKVBits = try c.decodeIfPresent(Int.self, forKey: .localKVBits)
        localKVGroupSize = try c.decodeIfPresent(Int.self, forKey: .localKVGroupSize)
        localQuantizedKVStart = try c.decodeIfPresent(Int.self, forKey: .localQuantizedKVStart)
        localMaxKVSize = try c.decodeIfPresent(Int.self, forKey: .localMaxKVSize)
        localPrefillStepSize = try c.decodeIfPresent(Int.self, forKey: .localPrefillStepSize)
        localWiredLimitMB = try c.decodeIfPresent(Int.self, forKey: .localWiredLimitMB)
        localStreamMode = try c.decodeIfPresent(MLXStreamMode.self, forKey: .localStreamMode) ?? localStreamMode
        enableCompiledBatchDecodeMultiSlot = try c.decodeIfPresent(
            Bool.self,
            forKey: .enableCompiledBatchDecodeMultiSlot
        ) ?? enableCompiledBatchDecodeMultiSlot
        runtimeProfile = try c.decodeIfPresent(RuntimeProfile.self, forKey: .runtimeProfile) ?? runtimeProfile
        enablePromptLookup = try c.decodeIfPresent(Bool.self, forKey: .enablePromptLookup) ?? enablePromptLookup
        speculativeDecodingProfile = try c
            .decodeIfPresent(SpeculativeDecodingProfile.self, forKey: .speculativeDecodingProfile)
            ?? speculativeDecodingProfile
        speculativeBlockSize = try c
            .decodeIfPresent(Int.self, forKey: .speculativeBlockSize) ?? speculativeBlockSize
        draftModelPaths = try c.decodeIfPresent([String: String].self, forKey: .draftModelPaths) ?? draftModelPaths
        maxPromptTokens = try c.decodeIfPresent(Int.self, forKey: .maxPromptTokens)
        maxQueueWaitMs = try c.decodeIfPresent(Double.self, forKey: .maxQueueWaitMs)
        distributedInference = try c
            .decodeIfPresent(DistributedInferenceConfig.self, forKey: .distributedInference) ?? distributedInference
    }

    static var defaultModelsDirectory: String {
        if let envDir = ProcessInfo.processInfo.environment["LLM_MODELS_DIR"] {
            return (envDir as NSString).expandingTildeInPath
        }
        return ("~/MLXModels" as NSString).expandingTildeInPath
    }

    static var configDirectory: String {
        if let override = ProcessInfo.processInfo.environment["LLMSERVERPLUS_CONFIG_DIR"], !override.isEmpty {
            return (override as NSString).expandingTildeInPath
        }
        return ("~/.llmserverplus" as NSString).expandingTildeInPath
    }

    static var configPath: String {
        if let override = ProcessInfo.processInfo.environment["LLMSERVERPLUS_CONFIG_PATH"], !override.isEmpty {
            return (override as NSString).expandingTildeInPath
        }
        return configDirectory + "/config.json"
    }

    static var defaultDiskCacheDirectory: String {
        configDirectory + "/disk-cache"
    }

    var defaultDiskCacheDirectoryPath: String {
        Self.defaultDiskCacheDirectory
    }

    var localHost: String {
        listenHost == "0.0.0.0" ? "127.0.0.1" : listenHost
    }

    /// The `Host` header allowlist the MCP Streamable-HTTP proxy should enforce.
    var effectiveMCPAllowedHosts: [String] {
        if let mcpAllowedHosts {
            return mcpAllowedHosts
        }
        return listenHost == "0.0.0.0"
            ? ["*"]
            : ["127.0.0.1:*", "localhost:*", "[::1]:*"]
    }

    func localURL(path: String, queryItems: [URLQueryItem] = []) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = localHost
        components.port = port
        components.path = path
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url
    }

    func authorizedRequest(
        url: URL,
        method: String = "GET",
        timeoutInterval: TimeInterval = 60
    ) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeoutInterval)
        request.httpMethod = method
        if let authToken, !authToken.isEmpty {
            request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    static func load() -> Result<ServerConfig, Error> {
        load(from: configPath)
    }

    static func load(from path: String) -> Result<ServerConfig, Error> {
        guard
            FileManager.default.fileExists(atPath: path),
            let data = FileManager.default.contents(atPath: path) else
        {
            return .success(ServerConfig())
        }
        do {
            let config = try JSONCoding.decode(ServerConfig.self, from: data)
            return .success(config)
        } catch {
            return .failure(error)
        }
    }

    func save() throws {
        try save(to: Self.configPath)
    }

    func save(to path: String) throws {
        try validateDiskCacheConfiguration()
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().path
        if !FileManager.default.fileExists(atPath: dir) {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        let fileURL = URL(fileURLWithPath: path)
        try data.write(to: fileURL, options: .atomic)
        // The config stores provider keys and auth tokens; keep it owner-only.
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: fileURL.path
        )
    }

    func validateDiskCacheConfiguration(
        configRoot: String = ServerConfig.configDirectory
    ) throws {
        _ = try PrefixCachePolicy(config: self).resolvedDiskCacheDirectoryURL(configRoot: configRoot)
    }

    func with(
        port: Int? = nil,
        modelsDirectory: String? = nil,
        authToken: String?? = nil,
        allowedOrigins: [String]? = nil,
        trustLoopback: Bool? = nil,
        listenHost: String? = nil,
        mcpEnabled: Bool? = nil,
        mcpAllowedHosts: [String]?? = nil,
        mcpServers: [MCPServerConfig]? = nil,
        providers: [RemoteProviderConfig]? = nil,
        logLevel: LogLevel? = nil,
        modelIdleTimeoutSeconds: Int? = nil,
        maxCachedModels: Int? = nil,
        maxConcurrentInferenceSlots: Int? = nil,
        maxInferenceQueueDepth: Int? = nil,
        maxPrefixCachesPerModel: Int? = nil,
        maxPrefixKeyTokens: Int? = nil,
        implicitSessionReuseFromUser: Bool? = nil,
        implicitSessionReuseFromPrefix: Bool? = nil,
        maxCarriedSessions: Int? = nil,
        enableDiskCache: Bool? = nil,
        diskCacheDirectory: String?? = nil,
        diskCacheMaxGB: Float? = nil,
        kvCachePolicy: KVCachePolicy? = nil,
        localTopP: Float?? = nil,
        localKVBits: Int?? = nil,
        localKVGroupSize: Int?? = nil,
        localQuantizedKVStart: Int?? = nil,
        localMaxKVSize: Int?? = nil,
        localPrefillStepSize: Int?? = nil,
        localWiredLimitMB: Int?? = nil,
        localStreamMode: MLXStreamMode? = nil,
        maxBodySizeBytes: Int? = nil,
        enableCompiledBatchDecodeMultiSlot: Bool? = nil,
        enablePromptLookup: Bool? = nil,
        runtimeProfile: RuntimeProfile? = nil,
        speculativeDecodingProfile: SpeculativeDecodingProfile? = nil,
        speculativeBlockSize: Int? = nil,
        draftModelPaths: [String: String]? = nil,
        distributedInference: DistributedInferenceConfig? = nil,
        maxPromptTokens: Int?? = nil,
        maxQueueWaitMs: Double?? = nil
    ) -> ServerConfig {
        var updated = self
        updated.port = port ?? updated.port
        updated.modelsDirectory = modelsDirectory ?? updated.modelsDirectory
        updated.authToken = authToken ?? updated.authToken
        updated.allowedOrigins = allowedOrigins ?? updated.allowedOrigins
        updated.trustLoopback = trustLoopback ?? updated.trustLoopback
        updated.listenHost = listenHost ?? updated.listenHost
        updated.mcpEnabled = mcpEnabled ?? updated.mcpEnabled
        updated.mcpAllowedHosts = mcpAllowedHosts ?? updated.mcpAllowedHosts
        updated.mcpServers = mcpServers ?? updated.mcpServers
        updated.providers = providers ?? updated.providers
        updated.logLevel = logLevel ?? updated.logLevel
        updated.modelIdleTimeoutSeconds = modelIdleTimeoutSeconds ?? updated.modelIdleTimeoutSeconds
        updated.maxCachedModels = maxCachedModels ?? updated.maxCachedModels
        updated.maxConcurrentInferenceSlots = maxConcurrentInferenceSlots ?? updated.maxConcurrentInferenceSlots
        updated.maxInferenceQueueDepth = maxInferenceQueueDepth ?? updated.maxInferenceQueueDepth
        updated.maxPrefixCachesPerModel = maxPrefixCachesPerModel ?? updated.maxPrefixCachesPerModel
        updated.maxPrefixKeyTokens = maxPrefixKeyTokens ?? updated.maxPrefixKeyTokens
        updated.implicitSessionReuseFromUser = implicitSessionReuseFromUser ?? updated.implicitSessionReuseFromUser
        updated.implicitSessionReuseFromPrefix = implicitSessionReuseFromPrefix
            ?? updated.implicitSessionReuseFromPrefix
        updated.maxCarriedSessions = maxCarriedSessions ?? updated.maxCarriedSessions
        updated.enableDiskCache = enableDiskCache ?? updated.enableDiskCache
        updated.diskCacheDirectory = diskCacheDirectory ?? updated.diskCacheDirectory
        updated.diskCacheMaxGB = diskCacheMaxGB ?? updated.diskCacheMaxGB
        updated.kvCachePolicy = kvCachePolicy ?? updated.kvCachePolicy
        updated.localTopP = localTopP ?? updated.localTopP
        updated.localKVBits = localKVBits ?? updated.localKVBits
        updated.localKVGroupSize = localKVGroupSize ?? updated.localKVGroupSize
        updated.localQuantizedKVStart = localQuantizedKVStart ?? updated.localQuantizedKVStart
        updated.localMaxKVSize = localMaxKVSize ?? updated.localMaxKVSize
        updated.localPrefillStepSize = localPrefillStepSize ?? updated.localPrefillStepSize
        updated.localWiredLimitMB = localWiredLimitMB ?? updated.localWiredLimitMB
        updated.localStreamMode = localStreamMode ?? updated.localStreamMode
        updated.maxBodySizeBytes = maxBodySizeBytes ?? updated.maxBodySizeBytes
        updated.enableCompiledBatchDecodeMultiSlot = enableCompiledBatchDecodeMultiSlot
            ?? updated.enableCompiledBatchDecodeMultiSlot
        updated.enablePromptLookup = enablePromptLookup ?? updated.enablePromptLookup
        updated.runtimeProfile = runtimeProfile ?? updated.runtimeProfile
        updated.speculativeDecodingProfile = speculativeDecodingProfile ?? updated.speculativeDecodingProfile
        updated.speculativeBlockSize = speculativeBlockSize ?? updated.speculativeBlockSize
        updated.draftModelPaths = draftModelPaths ?? updated.draftModelPaths
        updated.distributedInference = distributedInference ?? updated.distributedInference
        updated.maxPromptTokens = maxPromptTokens ?? updated.maxPromptTokens
        updated.maxQueueWaitMs = maxQueueWaitMs ?? updated.maxQueueWaitMs
        updated.clampInvariants()
        return updated
    }
}
