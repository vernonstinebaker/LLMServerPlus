import Foundation

public struct ServerConfig: Codable, Sendable {
    public var port: Int
    public var modelsDirectory: String
    public var authToken: String?
    public var allowedOrigins: [String]
    public var trustLoopback: Bool
    public var listenHost: String
    public var mcpEnabled: Bool
    /// Optional explicit allowlist for the `Host` header accepted by the MCP
    /// Streamable-HTTP proxy (`POST /mcp`). Each entry is a host pattern
    /// using the swift-sdk's matching rules (`host:port`, or `host:*` for any port).
    /// When `nil`, the effective list is derived from ``listenHost``: a server bound
    /// to `0.0.0.0` (i.e. `--expose`) accepts any Host, otherwise only loopback Hosts
    /// are accepted. The MCP layer's DNS-rebinding protection otherwise rejects
    /// non-localhost Host headers with HTTP 421, which breaks remote (e.g. Tailscale)
    /// MCP clients even when the HTTP server itself is exposed.
    public var mcpAllowedHosts: [String]?
    public var mcpServers: [MCPServerConfig]
    public var providers: [RemoteProviderConfig]
    public var logLevel: LogLevel
    public var modelIdleTimeoutSeconds: Int
    public var maxCachedModels: Int
    public var maxConcurrentInferenceSlots: Int
    public var maxInferenceQueueDepth: Int
    public var maxPrefixCachesPerModel: Int
    public var maxPrefixKeyTokens: Int
    public var implicitSessionReuseFromUser: Bool
    public var implicitSessionReuseFromPrefix: Bool
    public var maxCarriedSessions: Int
    public var enableDiskCache: Bool
    public var diskCacheDirectory: String?
    public var diskCacheMaxGB: Float
    public var kvCachePolicy: KVCachePolicy
    public var localTopP: Float?
    public var localKVBits: Int?
    public var localKVGroupSize: Int?
    public var localQuantizedKVStart: Int?
    public var localMaxKVSize: Int?
    public var localPrefillStepSize: Int?
    public var localWiredLimitMB: Int?
    public var localStreamMode: MLXStreamMode
    public var maxBodySizeBytes: Int
    public var enableCompiledBatchDecodeMultiSlot: Bool
    public var runtimeProfile: RuntimeProfile
    public var speculativeDecodingProfile: SpeculativeDecodingProfile
    public var speculativeBlockSize: Int
    /// Reject chat requests whose rendered prompt exceeds this many tokens before prefill. `nil` disables the bound.
    public var maxPromptTokens: Int?
    /// Fail queued requests that waited longer than this many milliseconds instead of starting them. `nil` disables the
    /// bound.
    public var maxQueueWaitMs: Double?
    public var draftModelPaths: [String: String]
    public var distributedInference: DistributedInferenceConfig

    public static let defaultPort = 5801

    private enum CodingKeys: String, CodingKey {
        case port
        case modelsDirectory
        case authToken
        case allowedOrigins
        case trustLoopback
        case listenHost
        case mcpEnabled
        case mcpAllowedHosts = "mcp_allowed_hosts"
        case mcpServers = "mcp_servers"
        case providers
        case logLevel
        case modelIdleTimeoutSeconds
        case maxCachedModels
        case maxConcurrentInferenceSlots
        case maxInferenceQueueDepth
        case maxPrefixCachesPerModel
        case maxPrefixKeyTokens
        case implicitSessionReuseFromUser
        case implicitSessionReuseFromPrefix
        case maxCarriedSessions
        case enableDiskCache
        case diskCacheDirectory
        case diskCacheMaxGB
        case kvCachePolicy
        case localTopP
        case localKVBits
        case localKVGroupSize
        case localQuantizedKVStart
        case localMaxKVSize
        case localPrefillStepSize
        case localWiredLimitMB
        case localStreamMode
        case maxBodySizeBytes
        case enableCompiledBatchDecodeMultiSlot
        case runtimeProfile
        case speculativeDecodingProfile
        case speculativeBlockSize
        case draftModelPaths
        case maxPromptTokens
        case maxQueueWaitMs
        case distributedInference = "distributed_inference"
    }

    public static var defaultModelsDirectory: String {
        if let envDir = ProcessInfo.processInfo.environment["LLM_MODELS_DIR"] {
            return (envDir as NSString).expandingTildeInPath
        }
        return ("~/MLXModels" as NSString).expandingTildeInPath
    }

    public static var configDirectory: String {
        if let override = ProcessInfo.processInfo.environment["LLMSERVERPLUS_CONFIG_DIR"], !override.isEmpty {
            return (override as NSString).expandingTildeInPath
        }
        return ("~/.llmserverplus" as NSString).expandingTildeInPath
    }

    public static var configPath: String {
        if let override = ProcessInfo.processInfo.environment["LLMSERVERPLUS_CONFIG_PATH"], !override.isEmpty {
            return (override as NSString).expandingTildeInPath
        }
        return configDirectory + "/config.json"
    }

    public static var defaultDiskCacheDirectory: String {
        configDirectory + "/disk-cache"
    }

    public var defaultDiskCacheDirectoryPath: String {
        Self.defaultDiskCacheDirectory
    }

    public init(
        port: Int = defaultPort,
        modelsDirectory: String? = nil,
        authToken: String? = nil,
        allowedOrigins: [String] = ["*"],
        trustLoopback: Bool = true,
        listenHost: String = "127.0.0.1",
        mcpEnabled: Bool = false,
        mcpAllowedHosts: [String]? = nil,
        mcpServers: [MCPServerConfig] = [],
        providers: [RemoteProviderConfig] = [],
        logLevel: LogLevel = .info,
        modelIdleTimeoutSeconds: Int = 600,
        maxCachedModels: Int = 2,
        maxConcurrentInferenceSlots: Int = 1,
        maxInferenceQueueDepth: Int = 10,
        maxPrefixCachesPerModel: Int = 2,
        maxPrefixKeyTokens: Int = 512,
        implicitSessionReuseFromUser: Bool = true,
        implicitSessionReuseFromPrefix: Bool = false,
        maxCarriedSessions: Int = 1,
        enableDiskCache: Bool = false,
        diskCacheDirectory: String? = nil,
        diskCacheMaxGB: Float = 10,
        kvCachePolicy: KVCachePolicy = .auto,
        localTopP: Float? = nil,
        localKVBits: Int? = nil,
        localKVGroupSize: Int? = nil,
        localQuantizedKVStart: Int? = nil,
        localMaxKVSize: Int? = nil,
        localPrefillStepSize: Int? = nil,
        localWiredLimitMB: Int? = nil,
        localStreamMode: MLXStreamMode = .scopedNewStream,
        maxBodySizeBytes: Int = 67_108_864,
        enableCompiledBatchDecodeMultiSlot: Bool = false,
        runtimeProfile: RuntimeProfile = .balanced,
        speculativeDecodingProfile: SpeculativeDecodingProfile = .off,
        speculativeBlockSize: Int = SpeculativeDecodingLimits.defaultBlockSize,
        draftModelPaths: [String: String] = [:],
        distributedInference: DistributedInferenceConfig = .init(),
        maxPromptTokens: Int? = nil,
        maxQueueWaitMs: Double? = nil
    ) {
        self.port = port
        self.modelsDirectory = modelsDirectory ?? Self.defaultModelsDirectory
        self.authToken = authToken
        self.allowedOrigins = allowedOrigins
        self.trustLoopback = trustLoopback
        self.listenHost = listenHost
        self.mcpEnabled = mcpEnabled
        self.mcpAllowedHosts = mcpAllowedHosts
        self.mcpServers = mcpServers
        self.providers = providers
        self.logLevel = logLevel
        self.modelIdleTimeoutSeconds = modelIdleTimeoutSeconds
        self.maxCachedModels = maxCachedModels
        self.maxConcurrentInferenceSlots = maxConcurrentInferenceSlots
        self.maxInferenceQueueDepth = maxInferenceQueueDepth
        self.maxPrefixCachesPerModel = maxPrefixCachesPerModel
        self.maxPrefixKeyTokens = maxPrefixKeyTokens
        self.implicitSessionReuseFromUser = implicitSessionReuseFromUser
        self.implicitSessionReuseFromPrefix = implicitSessionReuseFromPrefix
        self.maxCarriedSessions = max(1, maxCarriedSessions)
        self.enableDiskCache = enableDiskCache
        self.diskCacheDirectory = diskCacheDirectory
        self.diskCacheMaxGB = max(0.1, diskCacheMaxGB)
        self.kvCachePolicy = kvCachePolicy
        self.localTopP = localTopP
        self.localKVBits = localKVBits
        self.localKVGroupSize = localKVGroupSize
        self.localQuantizedKVStart = localQuantizedKVStart
        self.localMaxKVSize = localMaxKVSize
        self.localPrefillStepSize = localPrefillStepSize
        self.localWiredLimitMB = localWiredLimitMB
        self.localStreamMode = localStreamMode
        self.maxBodySizeBytes = max(1024, maxBodySizeBytes)
        self.enableCompiledBatchDecodeMultiSlot = enableCompiledBatchDecodeMultiSlot
        self.runtimeProfile = runtimeProfile
        self.speculativeDecodingProfile = speculativeDecodingProfile
        self.speculativeBlockSize = SpeculativeDecodingLimits.clampBlockSize(speculativeBlockSize)
        self.maxPromptTokens = maxPromptTokens
        self.maxQueueWaitMs = maxQueueWaitMs
        self.draftModelPaths = draftModelPaths
        self.distributedInference = distributedInference
    }

    public func with(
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
        runtimeProfile: RuntimeProfile? = nil,
        speculativeDecodingProfile: SpeculativeDecodingProfile? = nil,
        speculativeBlockSize: Int? = nil,
        draftModelPaths: [String: String]? = nil,
        distributedInference: DistributedInferenceConfig? = nil,
        maxPromptTokens: Int?? = nil,
        maxQueueWaitMs: Double?? = nil
    ) -> ServerConfig {
        let base = ServerConfig(
            port: port ?? self.port,
            modelsDirectory: modelsDirectory ?? self.modelsDirectory,
            authToken: authToken ?? self.authToken,
            allowedOrigins: allowedOrigins ?? self.allowedOrigins,
            trustLoopback: trustLoopback ?? self.trustLoopback,
            listenHost: listenHost ?? self.listenHost,
            mcpEnabled: mcpEnabled ?? self.mcpEnabled,
            mcpAllowedHosts: mcpAllowedHosts ?? self.mcpAllowedHosts,
            mcpServers: mcpServers ?? self.mcpServers,
            providers: providers ?? self.providers,
            logLevel: logLevel ?? self.logLevel,
            modelIdleTimeoutSeconds: modelIdleTimeoutSeconds ?? self.modelIdleTimeoutSeconds,
            maxCachedModels: maxCachedModels ?? self.maxCachedModels,
            maxConcurrentInferenceSlots: maxConcurrentInferenceSlots ?? self.maxConcurrentInferenceSlots,
            maxInferenceQueueDepth: maxInferenceQueueDepth ?? self.maxInferenceQueueDepth,
            maxPrefixCachesPerModel: maxPrefixCachesPerModel ?? self.maxPrefixCachesPerModel,
            maxPrefixKeyTokens: maxPrefixKeyTokens ?? self.maxPrefixKeyTokens,
            implicitSessionReuseFromUser: implicitSessionReuseFromUser ?? self.implicitSessionReuseFromUser,
            implicitSessionReuseFromPrefix: implicitSessionReuseFromPrefix ?? self.implicitSessionReuseFromPrefix,
            maxCarriedSessions: maxCarriedSessions ?? self.maxCarriedSessions,
            enableDiskCache: enableDiskCache ?? self.enableDiskCache,
            diskCacheDirectory: diskCacheDirectory ?? self.diskCacheDirectory,
            diskCacheMaxGB: diskCacheMaxGB ?? self.diskCacheMaxGB,
            kvCachePolicy: kvCachePolicy ?? self.kvCachePolicy,
            localTopP: localTopP ?? self.localTopP,
            localKVBits: localKVBits ?? self.localKVBits,
            localKVGroupSize: localKVGroupSize ?? self.localKVGroupSize,
            localQuantizedKVStart: localQuantizedKVStart ?? self.localQuantizedKVStart,
            localMaxKVSize: localMaxKVSize ?? self.localMaxKVSize,
            localPrefillStepSize: localPrefillStepSize ?? self.localPrefillStepSize,
            localWiredLimitMB: localWiredLimitMB ?? self.localWiredLimitMB,
            localStreamMode: localStreamMode ?? self.localStreamMode,
            maxBodySizeBytes: maxBodySizeBytes ?? self.maxBodySizeBytes,
            enableCompiledBatchDecodeMultiSlot: enableCompiledBatchDecodeMultiSlot
                ?? self.enableCompiledBatchDecodeMultiSlot,
            runtimeProfile: runtimeProfile ?? self.runtimeProfile,
            speculativeDecodingProfile: speculativeDecodingProfile ?? self.speculativeDecodingProfile,
            speculativeBlockSize: speculativeBlockSize ?? self.speculativeBlockSize
        )
        var updated = base
        updated.draftModelPaths = draftModelPaths ?? self.draftModelPaths
        updated.distributedInference = distributedInference ?? self.distributedInference
        updated.maxPromptTokens = maxPromptTokens ?? self.maxPromptTokens
        updated.maxQueueWaitMs = maxQueueWaitMs ?? self.maxQueueWaitMs
        return updated
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? Self.defaultPort
        modelsDirectory = try container.decodeIfPresent(String.self, forKey: .modelsDirectory) ?? Self
            .defaultModelsDirectory
        authToken = try container.decodeIfPresent(String.self, forKey: .authToken)
        allowedOrigins = try container.decodeIfPresent([String].self, forKey: .allowedOrigins) ?? ["*"]
        trustLoopback = try container.decodeIfPresent(Bool.self, forKey: .trustLoopback) ?? true
        listenHost = try container.decodeIfPresent(String.self, forKey: .listenHost) ?? "127.0.0.1"
        mcpEnabled = try container.decodeIfPresent(Bool.self, forKey: .mcpEnabled) ?? false
        mcpAllowedHosts = try container.decodeIfPresent([String].self, forKey: .mcpAllowedHosts)
        mcpServers = try container.decodeIfPresent([MCPServerConfig].self, forKey: .mcpServers) ?? []
        providers = try container.decodeIfPresent([RemoteProviderConfig].self, forKey: .providers) ?? []
        logLevel = try container.decodeIfPresent(LogLevel.self, forKey: .logLevel) ?? .info
        modelIdleTimeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .modelIdleTimeoutSeconds) ?? 600
        maxCachedModels = try container.decodeIfPresent(Int.self, forKey: .maxCachedModels) ?? 2
        maxConcurrentInferenceSlots = try max(
            1,
            container.decodeIfPresent(Int.self, forKey: .maxConcurrentInferenceSlots) ?? 1
        )
        maxInferenceQueueDepth = try max(0, container.decodeIfPresent(Int.self, forKey: .maxInferenceQueueDepth) ?? 10)
        maxPrefixCachesPerModel = try max(
            1,
            container.decodeIfPresent(Int.self, forKey: .maxPrefixCachesPerModel) ?? 2
        )
        maxPrefixKeyTokens = try max(
            0,
            container.decodeIfPresent(Int.self, forKey: .maxPrefixKeyTokens) ?? 512
        )
        implicitSessionReuseFromUser = try container
            .decodeIfPresent(Bool.self, forKey: .implicitSessionReuseFromUser) ?? true
        implicitSessionReuseFromPrefix = try container
            .decodeIfPresent(Bool.self, forKey: .implicitSessionReuseFromPrefix) ?? false
        maxCarriedSessions = try max(
            1,
            container.decodeIfPresent(Int.self, forKey: .maxCarriedSessions) ?? 1
        )
        enableDiskCache = try container.decodeIfPresent(Bool.self, forKey: .enableDiskCache) ?? false
        diskCacheDirectory = try container.decodeIfPresent(String.self, forKey: .diskCacheDirectory)
        diskCacheMaxGB = try max(
            0.1,
            container.decodeIfPresent(Float.self, forKey: .diskCacheMaxGB) ?? 10
        )
        kvCachePolicy = try container.decodeIfPresent(KVCachePolicy.self, forKey: .kvCachePolicy) ?? .auto
        localTopP = try container.decodeIfPresent(Float.self, forKey: .localTopP)
        localKVBits = try container.decodeIfPresent(Int.self, forKey: .localKVBits)
        localKVGroupSize = try container.decodeIfPresent(Int.self, forKey: .localKVGroupSize)
        localQuantizedKVStart = try container.decodeIfPresent(Int.self, forKey: .localQuantizedKVStart)
        localMaxKVSize = try container.decodeIfPresent(Int.self, forKey: .localMaxKVSize)
        localPrefillStepSize = try container.decodeIfPresent(Int.self, forKey: .localPrefillStepSize)
        localWiredLimitMB = try container.decodeIfPresent(Int.self, forKey: .localWiredLimitMB)
        localStreamMode = try container
            .decodeIfPresent(MLXStreamMode.self, forKey: .localStreamMode) ?? .scopedNewStream
        enableCompiledBatchDecodeMultiSlot = try container.decodeIfPresent(
            Bool.self, forKey: .enableCompiledBatchDecodeMultiSlot
        ) ?? false
        maxBodySizeBytes = try container.decodeIfPresent(
            Int.self, forKey: .maxBodySizeBytes
        ) ?? 67_108_864
        runtimeProfile = try container
            .decodeIfPresent(RuntimeProfile.self, forKey: .runtimeProfile) ?? .balanced
        speculativeDecodingProfile = try container
            .decodeIfPresent(SpeculativeDecodingProfile.self, forKey: .speculativeDecodingProfile) ?? .off
        speculativeBlockSize = try SpeculativeDecodingLimits.clampBlockSize(
            container.decodeIfPresent(Int.self, forKey: .speculativeBlockSize)
                ?? SpeculativeDecodingLimits.defaultBlockSize
        )
        draftModelPaths = try container.decodeIfPresent([String: String].self, forKey: .draftModelPaths) ?? [:]
        maxPromptTokens = try container.decodeIfPresent(Int.self, forKey: .maxPromptTokens)
        maxQueueWaitMs = try container.decodeIfPresent(Double.self, forKey: .maxQueueWaitMs)
        distributedInference = try container.decodeIfPresent(
            DistributedInferenceConfig.self,
            forKey: .distributedInference
        ) ?? .init()
    }

    public var localHost: String {
        listenHost == "0.0.0.0" ? "127.0.0.1" : listenHost
    }

    /// The `Host` header allowlist the MCP Streamable-HTTP proxy should enforce.
    ///
    /// - When ``mcpAllowedHosts`` is set explicitly, it is used verbatim.
    /// - Otherwise it is derived from ``listenHost``: a server bound to `0.0.0.0`
    ///   (i.e. started with `--expose`) accepts any Host header (`["*"]`), matching
    ///   the HTTP server's own exposed posture; a loopback-bound server keeps the
    ///   swift-sdk's default DNS-rebinding protection (`127.0.0.1`, `localhost`,
    ///   `[::1]` on any port).
    public var effectiveMCPAllowedHosts: [String] {
        if let mcpAllowedHosts {
            return mcpAllowedHosts
        }
        return listenHost == "0.0.0.0"
            ? ["*"]
            : ["127.0.0.1:*", "localhost:*", "[::1]:*"]
    }

    public func localURL(path: String, queryItems: [URLQueryItem] = []) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = localHost
        components.port = port
        components.path = path
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url
    }

    public func authorizedRequest(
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

    public static func load() -> Result<ServerConfig, Error> {
        load(from: configPath)
    }

    public static func load(from path: String) -> Result<ServerConfig, Error> {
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

    public func save() throws {
        try save(to: Self.configPath)
    }

    public func save(to path: String) throws {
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

    public func validateDiskCacheConfiguration(
        configRoot: String = ServerConfig.configDirectory
    ) throws {
        _ = try PrefixCachePolicy(config: self).resolvedDiskCacheDirectoryURL(configRoot: configRoot)
    }
}
