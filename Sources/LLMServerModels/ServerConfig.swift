import Foundation

public struct ServerConfig: Codable, Sendable, Equatable {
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
    public var enablePromptLookup: Bool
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

    enum CodingKeys: String, CodingKey {
        case port, modelsDirectory, authToken, allowedOrigins, trustLoopback, listenHost, mcpEnabled
        case mcpAllowedHosts = "mcp_allowed_hosts"
        case mcpServers = "mcp_servers"
        case providers, logLevel, modelIdleTimeoutSeconds, maxCachedModels, maxConcurrentInferenceSlots
        case maxInferenceQueueDepth, maxPrefixCachesPerModel, maxPrefixKeyTokens
        case implicitSessionReuseFromUser, implicitSessionReuseFromPrefix, maxCarriedSessions
        case enableDiskCache, diskCacheDirectory, diskCacheMaxGB, kvCachePolicy
        case localTopP, localKVBits, localKVGroupSize, localQuantizedKVStart, localMaxKVSize
        case localPrefillStepSize, localWiredLimitMB, localStreamMode, maxBodySizeBytes
        case enableCompiledBatchDecodeMultiSlot, enablePromptLookup, runtimeProfile, speculativeDecodingProfile
        case speculativeBlockSize, draftModelPaths, maxPromptTokens, maxQueueWaitMs
        case distributedInference = "distributed_inference"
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
        enablePromptLookup: Bool = false,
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
        self.maxCarriedSessions = maxCarriedSessions
        self.enableDiskCache = enableDiskCache
        self.diskCacheDirectory = diskCacheDirectory
        self.diskCacheMaxGB = diskCacheMaxGB
        self.kvCachePolicy = kvCachePolicy
        self.localTopP = localTopP
        self.localKVBits = localKVBits
        self.localKVGroupSize = localKVGroupSize
        self.localQuantizedKVStart = localQuantizedKVStart
        self.localMaxKVSize = localMaxKVSize
        self.localPrefillStepSize = localPrefillStepSize
        self.localWiredLimitMB = localWiredLimitMB
        self.localStreamMode = localStreamMode
        self.maxBodySizeBytes = maxBodySizeBytes
        self.enableCompiledBatchDecodeMultiSlot = enableCompiledBatchDecodeMultiSlot
        self.enablePromptLookup = enablePromptLookup
        self.runtimeProfile = runtimeProfile
        self.speculativeDecodingProfile = speculativeDecodingProfile
        self.speculativeBlockSize = speculativeBlockSize
        self.maxPromptTokens = maxPromptTokens
        self.maxQueueWaitMs = maxQueueWaitMs
        self.draftModelPaths = draftModelPaths
        self.distributedInference = distributedInference
        clampInvariants()
    }

    mutating func clampInvariants() {
        maxConcurrentInferenceSlots = max(1, maxConcurrentInferenceSlots)
        maxInferenceQueueDepth = max(0, maxInferenceQueueDepth)
        maxPrefixCachesPerModel = max(1, maxPrefixCachesPerModel)
        maxPrefixKeyTokens = max(0, maxPrefixKeyTokens)
        maxCarriedSessions = max(1, maxCarriedSessions)
        diskCacheMaxGB = max(0.1, diskCacheMaxGB)
        maxBodySizeBytes = max(1024, maxBodySizeBytes)
        speculativeBlockSize = SpeculativeDecodingLimits.clampBlockSize(speculativeBlockSize)
    }
}
