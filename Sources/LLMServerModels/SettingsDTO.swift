import Foundation

public struct SettingsDTO: Codable {
    public var port: Int
    public var modelsDirectory: String
    public var authToken: String?
    /// Presence indicator for the redacted `authToken`: responses never carry
    /// the token itself. Requests treat `nil`/omitted as "keep existing" and
    /// an explicit empty string as "clear".
    public var hasAuthToken: Bool
    public var allowedOrigins: [String]
    public var trustLoopback: Bool
    public var listenHost: String
    public var mcpEnabled: Bool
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
    public var runtimeProfile: RuntimeProfile
    public var speculativeDecodingProfile: SpeculativeDecodingProfile
    public var speculativeBlockSize: Int
    public var draftModelPaths: [String: String]
    public var distributedInference: DistributedInferenceConfig
    public var maxPromptTokens: Int?
    public var maxQueueWaitMs: Double?

    private enum CodingKeys: String, CodingKey {
        case port, modelsDirectory, authToken, hasAuthToken = "has_auth_token", allowedOrigins, trustLoopback,
             listenHost, mcpEnabled,
             logLevel,
             modelIdleTimeoutSeconds, maxCachedModels, maxConcurrentInferenceSlots, maxInferenceQueueDepth,
             maxPrefixCachesPerModel, maxPrefixKeyTokens, implicitSessionReuseFromUser,
             implicitSessionReuseFromPrefix, maxCarriedSessions, enableDiskCache, diskCacheDirectory, diskCacheMaxGB,
             kvCachePolicy,
             localTopP, localKVBits, localKVGroupSize, localQuantizedKVStart, localMaxKVSize, localPrefillStepSize,
             localWiredLimitMB, localStreamMode, runtimeProfile, speculativeDecodingProfile, speculativeBlockSize,
             draftModelPaths,
             distributedInference,
             maxPromptTokens,
             maxQueueWaitMs
    }

    public init(from config: ServerConfig) {
        port = config.port
        modelsDirectory = config.modelsDirectory
        authToken = nil
        hasAuthToken = config.authToken?.isEmpty == false
        allowedOrigins = config.allowedOrigins
        trustLoopback = config.trustLoopback
        listenHost = config.listenHost
        mcpEnabled = config.mcpEnabled
        logLevel = config.logLevel
        modelIdleTimeoutSeconds = config.modelIdleTimeoutSeconds
        maxCachedModels = config.maxCachedModels
        maxConcurrentInferenceSlots = config.maxConcurrentInferenceSlots
        maxInferenceQueueDepth = config.maxInferenceQueueDepth
        maxPrefixCachesPerModel = config.maxPrefixCachesPerModel
        maxPrefixKeyTokens = config.maxPrefixKeyTokens
        implicitSessionReuseFromUser = config.implicitSessionReuseFromUser
        implicitSessionReuseFromPrefix = config.implicitSessionReuseFromPrefix
        maxCarriedSessions = config.maxCarriedSessions
        enableDiskCache = config.enableDiskCache
        diskCacheDirectory = config.diskCacheDirectory
        diskCacheMaxGB = config.diskCacheMaxGB
        kvCachePolicy = config.kvCachePolicy
        localTopP = config.localTopP
        localKVBits = config.localKVBits
        localKVGroupSize = config.localKVGroupSize
        localQuantizedKVStart = config.localQuantizedKVStart
        localMaxKVSize = config.localMaxKVSize
        localPrefillStepSize = config.localPrefillStepSize
        localWiredLimitMB = config.localWiredLimitMB
        localStreamMode = config.localStreamMode
        runtimeProfile = config.runtimeProfile
        speculativeDecodingProfile = config.speculativeDecodingProfile
        speculativeBlockSize = config.speculativeBlockSize
        draftModelPaths = config.draftModelPaths
        distributedInference = config.distributedInference
        maxPromptTokens = config.maxPromptTokens
        maxQueueWaitMs = config.maxQueueWaitMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        port = try c.decode(Int.self, forKey: .port)
        modelsDirectory = try c.decode(String.self, forKey: .modelsDirectory)
        authToken = try c.decodeIfPresent(String.self, forKey: .authToken)
        hasAuthToken = try c.decodeIfPresent(Bool.self, forKey: .hasAuthToken) ?? false
        allowedOrigins = try c.decode([String].self, forKey: .allowedOrigins)
        trustLoopback = try c.decode(Bool.self, forKey: .trustLoopback)
        listenHost = try c.decode(String.self, forKey: .listenHost)
        mcpEnabled = try c.decode(Bool.self, forKey: .mcpEnabled)
        logLevel = try c.decode(LogLevel.self, forKey: .logLevel)
        let defaults = ServerConfig()
        modelIdleTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .modelIdleTimeoutSeconds) ?? defaults
            .modelIdleTimeoutSeconds
        maxCachedModels = try c.decodeIfPresent(Int.self, forKey: .maxCachedModels) ?? defaults.maxCachedModels
        maxConcurrentInferenceSlots = try c.decodeIfPresent(Int.self, forKey: .maxConcurrentInferenceSlots) ?? defaults
            .maxConcurrentInferenceSlots
        maxInferenceQueueDepth = try c.decodeIfPresent(Int.self, forKey: .maxInferenceQueueDepth) ?? defaults
            .maxInferenceQueueDepth
        maxPrefixCachesPerModel = try c.decodeIfPresent(Int.self, forKey: .maxPrefixCachesPerModel) ?? defaults
            .maxPrefixCachesPerModel
        maxPrefixKeyTokens = try c.decodeIfPresent(Int.self, forKey: .maxPrefixKeyTokens) ?? defaults
            .maxPrefixKeyTokens
        implicitSessionReuseFromUser = try c.decodeIfPresent(
            Bool.self, forKey: .implicitSessionReuseFromUser
        ) ?? defaults.implicitSessionReuseFromUser
        implicitSessionReuseFromPrefix = try c.decodeIfPresent(
            Bool.self, forKey: .implicitSessionReuseFromPrefix
        ) ?? defaults.implicitSessionReuseFromPrefix
        maxCarriedSessions = try c.decodeIfPresent(Int.self, forKey: .maxCarriedSessions) ?? defaults
            .maxCarriedSessions
        enableDiskCache = try c.decodeIfPresent(Bool.self, forKey: .enableDiskCache) ?? defaults.enableDiskCache
        diskCacheDirectory = try c.decodeIfPresent(String.self, forKey: .diskCacheDirectory)
        diskCacheMaxGB = try c.decodeIfPresent(Float.self, forKey: .diskCacheMaxGB) ?? defaults.diskCacheMaxGB
        kvCachePolicy = try c.decodeIfPresent(KVCachePolicy.self, forKey: .kvCachePolicy) ?? defaults.kvCachePolicy
        localTopP = try c.decodeIfPresent(Float.self, forKey: .localTopP)
        localKVBits = try c.decodeIfPresent(Int.self, forKey: .localKVBits)
        localKVGroupSize = try c.decodeIfPresent(Int.self, forKey: .localKVGroupSize)
        localQuantizedKVStart = try c.decodeIfPresent(Int.self, forKey: .localQuantizedKVStart)
        localMaxKVSize = try c.decodeIfPresent(Int.self, forKey: .localMaxKVSize)
        localPrefillStepSize = try c.decodeIfPresent(Int.self, forKey: .localPrefillStepSize)
        localWiredLimitMB = try c.decodeIfPresent(Int.self, forKey: .localWiredLimitMB)
        localStreamMode = try c.decodeIfPresent(MLXStreamMode.self, forKey: .localStreamMode) ?? defaults
            .localStreamMode
        runtimeProfile = try c.decodeIfPresent(RuntimeProfile.self, forKey: .runtimeProfile) ?? defaults
            .runtimeProfile
        speculativeDecodingProfile = try c.decodeIfPresent(
            SpeculativeDecodingProfile.self,
            forKey: .speculativeDecodingProfile
        ) ?? defaults.speculativeDecodingProfile
        speculativeBlockSize = try SpeculativeDecodingLimits.clampBlockSize(
            c.decodeIfPresent(Int.self, forKey: .speculativeBlockSize) ?? defaults.speculativeBlockSize
        )
        draftModelPaths = try c.decodeIfPresent([String: String].self, forKey: .draftModelPaths) ?? defaults
            .draftModelPaths
        maxPromptTokens = try c.decodeIfPresent(Int.self, forKey: .maxPromptTokens) ?? defaults.maxPromptTokens
        maxQueueWaitMs = try c.decodeIfPresent(Double.self, forKey: .maxQueueWaitMs) ?? defaults.maxQueueWaitMs
        distributedInference = try c.decodeIfPresent(DistributedInferenceConfig.self, forKey: .distributedInference)
            ?? defaults.distributedInference
    }

    public func apply(to config: ServerConfig) -> ServerConfig {
        let effectiveAuthToken: String?? = switch authToken {
        case nil:
            nil
        case .some(""):
            .some(nil)
        case let .some(value):
            .some(value)
        }
        return config.with(
            port: port,
            modelsDirectory: modelsDirectory,
            authToken: effectiveAuthToken,
            allowedOrigins: allowedOrigins,
            trustLoopback: trustLoopback,
            listenHost: listenHost,
            mcpEnabled: mcpEnabled,
            logLevel: logLevel,
            modelIdleTimeoutSeconds: modelIdleTimeoutSeconds,
            maxCachedModels: maxCachedModels,
            maxConcurrentInferenceSlots: maxConcurrentInferenceSlots,
            maxInferenceQueueDepth: maxInferenceQueueDepth,
            maxPrefixCachesPerModel: maxPrefixCachesPerModel,
            maxPrefixKeyTokens: maxPrefixKeyTokens,
            implicitSessionReuseFromUser: implicitSessionReuseFromUser,
            implicitSessionReuseFromPrefix: implicitSessionReuseFromPrefix,
            maxCarriedSessions: maxCarriedSessions,
            enableDiskCache: enableDiskCache,
            diskCacheDirectory: .some(diskCacheDirectory),
            diskCacheMaxGB: diskCacheMaxGB,
            kvCachePolicy: kvCachePolicy,
            localTopP: .some(localTopP),
            localKVBits: .some(localKVBits),
            localKVGroupSize: .some(localKVGroupSize),
            localQuantizedKVStart: .some(localQuantizedKVStart),
            localMaxKVSize: .some(localMaxKVSize),
            localPrefillStepSize: .some(localPrefillStepSize),
            localWiredLimitMB: .some(localWiredLimitMB),
            localStreamMode: localStreamMode,
            runtimeProfile: runtimeProfile,
            speculativeDecodingProfile: speculativeDecodingProfile,
            speculativeBlockSize: speculativeBlockSize,
            draftModelPaths: draftModelPaths,
            distributedInference: distributedInference,
            maxPromptTokens: .some(maxPromptTokens),
            maxQueueWaitMs: .some(maxQueueWaitMs)
        )
    }
}
