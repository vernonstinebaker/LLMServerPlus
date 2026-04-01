import Foundation

public struct SettingsDTO: Codable {
    public var port: Int
    public var modelsDirectory: String
    public var authToken: String?
    public var allowedOrigins: [String]
    public var trustLoopback: Bool
    public var listenHost: String
    public var mcpEnabled: Bool
    public var relayEnabled: Bool
    public var logLevel: LogLevel
    public var modelIdleTimeoutSeconds: Int
    public var maxCachedModels: Int
    public var maxConcurrentInferenceSlots: Int
    public var maxInferenceQueueDepth: Int

    private enum CodingKeys: String, CodingKey {
        case port, modelsDirectory, authToken, allowedOrigins, trustLoopback, listenHost, mcpEnabled, relayEnabled, logLevel, modelIdleTimeoutSeconds, maxCachedModels, maxConcurrentInferenceSlots, maxInferenceQueueDepth
    }

    public init(from config: ServerConfig) {
        self.port = config.port
        self.modelsDirectory = config.modelsDirectory
        self.authToken = config.authToken
        self.allowedOrigins = config.allowedOrigins
        self.trustLoopback = config.trustLoopback
        self.listenHost = config.listenHost
        self.mcpEnabled = config.mcpEnabled
        self.relayEnabled = config.relayEnabled
        self.logLevel = config.logLevel
        self.modelIdleTimeoutSeconds = config.modelIdleTimeoutSeconds
        self.maxCachedModels = config.maxCachedModels
        self.maxConcurrentInferenceSlots = config.maxConcurrentInferenceSlots
        self.maxInferenceQueueDepth = config.maxInferenceQueueDepth
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        port = try c.decode(Int.self, forKey: .port)
        modelsDirectory = try c.decode(String.self, forKey: .modelsDirectory)
        authToken = try c.decodeIfPresent(String.self, forKey: .authToken)
        allowedOrigins = try c.decode([String].self, forKey: .allowedOrigins)
        trustLoopback = try c.decode(Bool.self, forKey: .trustLoopback)
        listenHost = try c.decode(String.self, forKey: .listenHost)
        mcpEnabled = try c.decode(Bool.self, forKey: .mcpEnabled)
        relayEnabled = try c.decode(Bool.self, forKey: .relayEnabled)
        logLevel = try c.decode(LogLevel.self, forKey: .logLevel)
        let defaults = ServerConfig()
        modelIdleTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .modelIdleTimeoutSeconds) ?? defaults.modelIdleTimeoutSeconds
        maxCachedModels = try c.decodeIfPresent(Int.self, forKey: .maxCachedModels) ?? defaults.maxCachedModels
        maxConcurrentInferenceSlots = try c.decodeIfPresent(Int.self, forKey: .maxConcurrentInferenceSlots) ?? defaults.maxConcurrentInferenceSlots
        maxInferenceQueueDepth = try c.decodeIfPresent(Int.self, forKey: .maxInferenceQueueDepth) ?? defaults.maxInferenceQueueDepth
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
            relayEnabled: relayEnabled,
            logLevel: logLevel,
            modelIdleTimeoutSeconds: modelIdleTimeoutSeconds,
            maxCachedModels: maxCachedModels,
            maxConcurrentInferenceSlots: maxConcurrentInferenceSlots,
            maxInferenceQueueDepth: maxInferenceQueueDepth
        )
    }
}
