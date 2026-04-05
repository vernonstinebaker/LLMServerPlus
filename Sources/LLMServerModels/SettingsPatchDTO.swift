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
    public var kvCachePolicy: KVCachePolicy?

    private enum CodingKeys: String, CodingKey {
        case port, modelsDirectory, authToken, allowedOrigins, trustLoopback, listenHost, mcpEnabled, logLevel,
             modelIdleTimeoutSeconds, maxCachedModels, maxConcurrentInferenceSlots, maxInferenceQueueDepth,
             maxPrefixCachesPerModel, maxPrefixKeyTokens, kvCachePolicy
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
        kvCachePolicy = try c.decodeIfPresent(KVCachePolicy.self, forKey: .kvCachePolicy)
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
        try c.encodeIfPresent(kvCachePolicy, forKey: .kvCachePolicy)
    }

    public func apply(to config: ServerConfig) -> ServerConfig {
        config.with(
            port: port,
            modelsDirectory: modelsDirectory,
            authToken: authToken,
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
            kvCachePolicy: kvCachePolicy
        )
    }
}
