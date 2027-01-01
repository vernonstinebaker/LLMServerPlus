import Foundation

public struct SettingsPatchDTO: Codable {
    public var port: Int?
    public var modelsDirectory: String?
    public var authToken: String??
    public var allowedOrigins: [String]?
    public var trustLoopback: Bool?
    public var listenHost: String?
    public var mcpEnabled: Bool?
    public var logLevel: LogLevel?
    public var modelIdleTimeoutSeconds: Int?
    public var maxCachedModels: Int?
    public var maxConcurrentInferenceSlots: Int?
    public var maxInferenceQueueDepth: Int?
    public var maxPrefixCachesPerModel: Int?
    public var maxPrefixKeyTokens: Int?
    public var implicitSessionReuseFromUser: Bool?
    public var implicitSessionReuseFromPrefix: Bool?
    public var maxCarriedSessions: Int?
    public var enableDiskCache: Bool?
    public var diskCacheDirectory: String??
    public var diskCacheMaxGB: Float?
    public var kvCachePolicy: KVCachePolicy?
    public var localTopP: Float??
    public var localKVBits: Int??
    public var localKVGroupSize: Int??
    public var localQuantizedKVStart: Int??
    public var localMaxKVSize: Int??
    public var localPrefillStepSize: Int??
    public var localWiredLimitMB: Int??
    public var localStreamMode: MLXStreamMode?
    public var enablePromptLookup: Bool?
    public var runtimeProfile: RuntimeProfile?
    public var speculativeDecodingProfile: SpeculativeDecodingProfile?
    public var speculativeBlockSize: Int?
    public var maxPromptTokens: Int??
    public var maxQueueWaitMs: Double??
    public var draftModelPaths: [String: String]?
    public var distributedInference: DistributedInferenceConfig?

    public init() {}

    enum CodingKeys: String, CodingKey {
        case port, modelsDirectory, authToken, allowedOrigins, trustLoopback, listenHost, mcpEnabled,
             logLevel, modelIdleTimeoutSeconds, maxCachedModels, maxConcurrentInferenceSlots,
             maxInferenceQueueDepth, maxPrefixCachesPerModel, maxPrefixKeyTokens,
             implicitSessionReuseFromUser, implicitSessionReuseFromPrefix, maxCarriedSessions,
             enableDiskCache, diskCacheDirectory, diskCacheMaxGB, kvCachePolicy,
             localTopP, localKVBits, localKVGroupSize, localQuantizedKVStart, localMaxKVSize,
             localPrefillStepSize, localWiredLimitMB, localStreamMode, enablePromptLookup, runtimeProfile,
             speculativeDecodingProfile, speculativeBlockSize, maxPromptTokens, maxQueueWaitMs,
             draftModelPaths, distributedInference
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try decodeServerFields(from: c)
        try decodeLocalAndSpeculativeFields(from: c)
    }

    private mutating func decodeServerFields(from c: KeyedDecodingContainer<CodingKeys>) throws {
        port = try c.decodeIfPresent(Int.self, forKey: .port)
        modelsDirectory = try c.decodeIfPresent(String.self, forKey: .modelsDirectory)
        allowedOrigins = try c.decodeIfPresent([String].self, forKey: .allowedOrigins)
        trustLoopback = try c.decodeIfPresent(Bool.self, forKey: .trustLoopback)
        listenHost = try c.decodeIfPresent(String.self, forKey: .listenHost)
        mcpEnabled = try c.decodeIfPresent(Bool.self, forKey: .mcpEnabled)
        logLevel = try c.decodeIfPresent(LogLevel.self, forKey: .logLevel)
        modelIdleTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .modelIdleTimeoutSeconds)
        maxCachedModels = try c.decodeIfPresent(Int.self, forKey: .maxCachedModels)
        maxConcurrentInferenceSlots = try c.decodeIfPresent(Int.self, forKey: .maxConcurrentInferenceSlots)
        maxInferenceQueueDepth = try c.decodeIfPresent(Int.self, forKey: .maxInferenceQueueDepth)
        maxPrefixCachesPerModel = try c.decodeIfPresent(Int.self, forKey: .maxPrefixCachesPerModel)
        maxPrefixKeyTokens = try c.decodeIfPresent(Int.self, forKey: .maxPrefixKeyTokens)
        implicitSessionReuseFromUser = try c.decodeIfPresent(Bool.self, forKey: .implicitSessionReuseFromUser)
        implicitSessionReuseFromPrefix = try c.decodeIfPresent(Bool.self, forKey: .implicitSessionReuseFromPrefix)
        maxCarriedSessions = try c.decodeIfPresent(Int.self, forKey: .maxCarriedSessions)
        enableDiskCache = try c.decodeIfPresent(Bool.self, forKey: .enableDiskCache)
        diskCacheDirectory = try Self.decodeOptional(String.self, c, key: .diskCacheDirectory)
        diskCacheMaxGB = try c.decodeIfPresent(Float.self, forKey: .diskCacheMaxGB)
        authToken = try Self.decodeOptional(String.self, c, key: .authToken)
    }

    private mutating func decodeLocalAndSpeculativeFields(from c: KeyedDecodingContainer<CodingKeys>) throws {
        kvCachePolicy = try c.decodeIfPresent(KVCachePolicy.self, forKey: .kvCachePolicy)
        localTopP = try Self.decodeOptional(Float.self, c, key: .localTopP)
        localKVBits = try Self.decodeOptional(Int.self, c, key: .localKVBits)
        localKVGroupSize = try Self.decodeOptional(Int.self, c, key: .localKVGroupSize)
        localQuantizedKVStart = try Self.decodeOptional(Int.self, c, key: .localQuantizedKVStart)
        localMaxKVSize = try Self.decodeOptional(Int.self, c, key: .localMaxKVSize)
        localPrefillStepSize = try Self.decodeOptional(Int.self, c, key: .localPrefillStepSize)
        localWiredLimitMB = try Self.decodeOptional(Int.self, c, key: .localWiredLimitMB)
        localStreamMode = try c.decodeIfPresent(MLXStreamMode.self, forKey: .localStreamMode)
        enablePromptLookup = try c.decodeIfPresent(Bool.self, forKey: .enablePromptLookup)
        runtimeProfile = try c.decodeIfPresent(RuntimeProfile.self, forKey: .runtimeProfile)
        speculativeDecodingProfile = try c.decodeIfPresent(
            SpeculativeDecodingProfile.self,
            forKey: .speculativeDecodingProfile
        )
        speculativeBlockSize = try c.decodeIfPresent(Int.self, forKey: .speculativeBlockSize)
            .map(SpeculativeDecodingLimits.clampBlockSize)
        maxPromptTokens = try Self.decodeOptional(Int.self, c, key: .maxPromptTokens)
        maxQueueWaitMs = try Self.decodeOptional(Double.self, c, key: .maxQueueWaitMs)
        draftModelPaths = try c.decodeIfPresent([String: String].self, forKey: .draftModelPaths)
        distributedInference = try c.decodeIfPresent(DistributedInferenceConfig.self, forKey: .distributedInference)
    }

    private static func decodeOptional<T: Decodable>(
        _ type: T.Type,
        _ c: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) throws -> T?? {
        guard c.contains(key) else { return nil }
        if let decoded = try c.decodeIfPresent(T.self, forKey: key) {
            return .some(.some(decoded))
        }
        return .some(nil)
    }
}
