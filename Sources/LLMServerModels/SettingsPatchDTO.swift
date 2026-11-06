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
    public var runtimeProfile: RuntimeProfile?
    public var speculativeDecodingProfile: SpeculativeDecodingProfile?
    public var speculativeBlockSize: Int?
    public var maxPromptTokens: Int??
    public var maxQueueWaitMs: Double??
    public var draftModelPaths: [String: String]?
    public var distributedInference: DistributedInferenceConfig?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case port, modelsDirectory, authToken, allowedOrigins, trustLoopback, listenHost, mcpEnabled,
             logLevel,
             modelIdleTimeoutSeconds, maxCachedModels, maxConcurrentInferenceSlots, maxInferenceQueueDepth,
             maxPrefixCachesPerModel, maxPrefixKeyTokens, implicitSessionReuseFromUser,
             implicitSessionReuseFromPrefix, maxCarriedSessions, enableDiskCache, diskCacheDirectory, diskCacheMaxGB,
             kvCachePolicy,
             localTopP, localKVBits, localKVGroupSize, localQuantizedKVStart, localMaxKVSize, localPrefillStepSize,
             localWiredLimitMB, localStreamMode, runtimeProfile, speculativeDecodingProfile, speculativeBlockSize,
             maxPromptTokens, maxQueueWaitMs,
             draftModelPaths,
             distributedInference
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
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
        implicitSessionReuseFromPrefix = try c.decodeIfPresent(
            Bool.self, forKey: .implicitSessionReuseFromPrefix
        )
        maxCarriedSessions = try c.decodeIfPresent(Int.self, forKey: .maxCarriedSessions)
        enableDiskCache = try c.decodeIfPresent(Bool.self, forKey: .enableDiskCache)
        if c.contains(.diskCacheDirectory) {
            diskCacheDirectory = try c.decodeIfPresent(String.self, forKey: .diskCacheDirectory)
        } else {
            diskCacheDirectory = nil
        }
        diskCacheMaxGB = try c.decodeIfPresent(Float.self, forKey: .diskCacheMaxGB)
        kvCachePolicy = try c.decodeIfPresent(KVCachePolicy.self, forKey: .kvCachePolicy)
        if c.contains(.localTopP) {
            localTopP = try c.decodeIfPresent(Float.self, forKey: .localTopP)
        } else {
            localTopP = nil
        }
        if c.contains(.localKVBits) {
            localKVBits = try c.decodeIfPresent(Int.self, forKey: .localKVBits)
        } else {
            localKVBits = nil
        }
        if c.contains(.localKVGroupSize) {
            localKVGroupSize = try c.decodeIfPresent(Int.self, forKey: .localKVGroupSize)
        } else {
            localKVGroupSize = nil
        }
        if c.contains(.localQuantizedKVStart) {
            localQuantizedKVStart = try c.decodeIfPresent(Int.self, forKey: .localQuantizedKVStart)
        } else {
            localQuantizedKVStart = nil
        }
        if c.contains(.localMaxKVSize) {
            localMaxKVSize = try c.decodeIfPresent(Int.self, forKey: .localMaxKVSize)
        } else {
            localMaxKVSize = nil
        }
        if c.contains(.localPrefillStepSize) {
            localPrefillStepSize = try c.decodeIfPresent(Int.self, forKey: .localPrefillStepSize)
        } else {
            localPrefillStepSize = nil
        }
        if c.contains(.localWiredLimitMB) {
            localWiredLimitMB = try c.decodeIfPresent(Int.self, forKey: .localWiredLimitMB)
        } else {
            localWiredLimitMB = nil
        }
        localStreamMode = try c.decodeIfPresent(MLXStreamMode.self, forKey: .localStreamMode)
        runtimeProfile = try c.decodeIfPresent(RuntimeProfile.self, forKey: .runtimeProfile)
        speculativeDecodingProfile = try c.decodeIfPresent(
            SpeculativeDecodingProfile.self,
            forKey: .speculativeDecodingProfile
        )
        if let rawBlockSize = try c.decodeIfPresent(Int.self, forKey: .speculativeBlockSize) {
            speculativeBlockSize = SpeculativeDecodingLimits.clampBlockSize(rawBlockSize)
        } else {
            speculativeBlockSize = nil
        }
        maxPromptTokens = try Self.decodeOptional(Int.self, c, key: .maxPromptTokens)
        maxQueueWaitMs = try Self.decodeOptional(Double.self, c, key: .maxQueueWaitMs)
        draftModelPaths = try c.decodeIfPresent([String: String].self, forKey: .draftModelPaths)
        distributedInference = try c.decodeIfPresent(DistributedInferenceConfig.self, forKey: .distributedInference)
        if c.contains(.authToken) {
            authToken = try c.decodeIfPresent(String.self, forKey: .authToken)
        } else {
            authToken = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(port, forKey: .port)
        try c.encodeIfPresent(modelsDirectory, forKey: .modelsDirectory)
        try c.encodeIfPresent(allowedOrigins, forKey: .allowedOrigins)
        try c.encodeIfPresent(trustLoopback, forKey: .trustLoopback)
        try c.encodeIfPresent(listenHost, forKey: .listenHost)
        try c.encodeIfPresent(mcpEnabled, forKey: .mcpEnabled)
        try c.encodeIfPresent(logLevel, forKey: .logLevel)
        try c.encodeIfPresent(modelIdleTimeoutSeconds, forKey: .modelIdleTimeoutSeconds)
        try c.encodeIfPresent(maxCachedModels, forKey: .maxCachedModels)
        try c.encodeIfPresent(maxConcurrentInferenceSlots, forKey: .maxConcurrentInferenceSlots)
        try c.encodeIfPresent(maxInferenceQueueDepth, forKey: .maxInferenceQueueDepth)
        try c.encodeIfPresent(maxPrefixCachesPerModel, forKey: .maxPrefixCachesPerModel)
        try c.encodeIfPresent(maxPrefixKeyTokens, forKey: .maxPrefixKeyTokens)
        try c.encodeIfPresent(implicitSessionReuseFromUser, forKey: .implicitSessionReuseFromUser)
        try c.encodeIfPresent(implicitSessionReuseFromPrefix, forKey: .implicitSessionReuseFromPrefix)
        try c.encodeIfPresent(maxCarriedSessions, forKey: .maxCarriedSessions)
        try c.encodeIfPresent(enableDiskCache, forKey: .enableDiskCache)
        try encode(diskCacheDirectory, into: &c, forKey: .diskCacheDirectory)
        try c.encodeIfPresent(diskCacheMaxGB, forKey: .diskCacheMaxGB)
        try c.encodeIfPresent(kvCachePolicy, forKey: .kvCachePolicy)
        try encode(localTopP, into: &c, forKey: .localTopP)
        try encode(localKVBits, into: &c, forKey: .localKVBits)
        try encode(localKVGroupSize, into: &c, forKey: .localKVGroupSize)
        try encode(localQuantizedKVStart, into: &c, forKey: .localQuantizedKVStart)
        try encode(localMaxKVSize, into: &c, forKey: .localMaxKVSize)
        try encode(localPrefillStepSize, into: &c, forKey: .localPrefillStepSize)
        try encode(localWiredLimitMB, into: &c, forKey: .localWiredLimitMB)
        try c.encodeIfPresent(localStreamMode, forKey: .localStreamMode)
        try c.encodeIfPresent(runtimeProfile, forKey: .runtimeProfile)
        try c.encodeIfPresent(speculativeDecodingProfile, forKey: .speculativeDecodingProfile)
        try c.encodeIfPresent(speculativeBlockSize, forKey: .speculativeBlockSize)
        if maxPromptTokens != nil {
            try encode(maxPromptTokens, into: &c, forKey: .maxPromptTokens)
        }
        if maxQueueWaitMs != nil {
            try encode(maxQueueWaitMs, into: &c, forKey: .maxQueueWaitMs)
        }
        try c.encodeIfPresent(draftModelPaths, forKey: .draftModelPaths)
        try c.encodeIfPresent(distributedInference, forKey: .distributedInference)
    }

    private static func decodeOptional<T: Decodable>(
        _ type: T.Type, _ c: KeyedDecodingContainer<CodingKeys>, key: CodingKeys
    ) throws -> T?? {
        guard c.contains(key) else { return nil }
        if let decoded = try c.decodeIfPresent(T.self, forKey: key) {
            return .some(.some(decoded))
        }
        return .some(nil)
    }

    public func apply(to config: ServerConfig) -> ServerConfig {
        // Redaction contract: omitted/nil keeps the stored token; an explicit
        // empty string clears it.
        let effectiveAuthToken: String?? = switch authToken {
        case nil, .some(.none):
            authToken
        case .some(.some("")):
            .some(nil)
        case let .some(.some(value)):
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
            diskCacheDirectory: diskCacheDirectory,
            diskCacheMaxGB: diskCacheMaxGB,
            kvCachePolicy: kvCachePolicy,
            localTopP: localTopP,
            localKVBits: localKVBits,
            localKVGroupSize: localKVGroupSize,
            localQuantizedKVStart: localQuantizedKVStart,
            localMaxKVSize: localMaxKVSize,
            localPrefillStepSize: localPrefillStepSize,
            localWiredLimitMB: localWiredLimitMB,
            localStreamMode: localStreamMode,
            runtimeProfile: runtimeProfile,
            speculativeDecodingProfile: speculativeDecodingProfile,
            speculativeBlockSize: speculativeBlockSize,
            draftModelPaths: draftModelPaths,
            distributedInference: distributedInference,
            maxPromptTokens: maxPromptTokens,
            maxQueueWaitMs: maxQueueWaitMs
        )
    }

    private func encode(
        _ value: Double??,
        into container: inout KeyedEncodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws {
        if let value {
            try container.encode(value, forKey: key)
        } else if value != nil {
            try container.encodeNil(forKey: key)
        }
    }

    private func encode(
        _ value: String??,
        into container: inout KeyedEncodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws {
        if let value {
            try container.encode(value, forKey: key)
        } else if value != nil {
            try container.encodeNil(forKey: key)
        }
    }

    private func encode(
        _ value: Float??,
        into container: inout KeyedEncodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws {
        if let value {
            try container.encode(value, forKey: key)
        } else if value != nil {
            try container.encodeNil(forKey: key)
        }
    }

    private func encode(
        _ value: Int??,
        into container: inout KeyedEncodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws {
        if let value {
            try container.encode(value, forKey: key)
        } else if value != nil {
            try container.encodeNil(forKey: key)
        }
    }
}
