import Foundation

public struct ServerConfig: Codable, Sendable {
    public var port: Int
    public var modelsDirectory: String
    public var authToken: String?
    public var allowedOrigins: [String]
    public var trustLoopback: Bool
    public var listenHost: String
    public var mcpEnabled: Bool
    public var mcpServers: [MCPServerConfig]
    public var providers: [RemoteProviderConfig]
    public var logLevel: LogLevel
    public var modelIdleTimeoutSeconds: Int
    public var maxCachedModels: Int
    public var maxConcurrentInferenceSlots: Int
    public var maxInferenceQueueDepth: Int

    public static let defaultPort = 5801

    private enum CodingKeys: String, CodingKey {
        case port
        case modelsDirectory
        case authToken
        case allowedOrigins
        case trustLoopback
        case listenHost
        case mcpEnabled
        case mcpServers = "mcp_servers"
        case providers
        case logLevel
        case modelIdleTimeoutSeconds
        case maxCachedModels
        case maxConcurrentInferenceSlots
        case maxInferenceQueueDepth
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

    public init(
        port: Int = defaultPort,
        modelsDirectory: String? = nil,
        authToken: String? = nil,
        allowedOrigins: [String] = ["*"],
        trustLoopback: Bool = true,
        listenHost: String = "127.0.0.1",
        mcpEnabled: Bool = false,
        mcpServers: [MCPServerConfig] = [],
        providers: [RemoteProviderConfig] = [],
        logLevel: LogLevel = .info,
        modelIdleTimeoutSeconds: Int = 600,
        maxCachedModels: Int = 2,
        maxConcurrentInferenceSlots: Int = 1,
        maxInferenceQueueDepth: Int = 10
    ) {
        self.port = port
        self.modelsDirectory = modelsDirectory ?? Self.defaultModelsDirectory
        self.authToken = authToken
        self.allowedOrigins = allowedOrigins
        self.trustLoopback = trustLoopback
        self.listenHost = listenHost
        self.mcpEnabled = mcpEnabled
        self.mcpServers = mcpServers
        self.providers = providers
        self.logLevel = logLevel
        self.modelIdleTimeoutSeconds = modelIdleTimeoutSeconds
        self.maxCachedModels = maxCachedModels
        self.maxConcurrentInferenceSlots = maxConcurrentInferenceSlots
        self.maxInferenceQueueDepth = maxInferenceQueueDepth
    }

    public func with(
        port: Int? = nil,
        modelsDirectory: String? = nil,
        authToken: String?? = nil,
        allowedOrigins: [String]? = nil,
        trustLoopback: Bool? = nil,
        listenHost: String? = nil,
        mcpEnabled: Bool? = nil,
        mcpServers: [MCPServerConfig]? = nil,
        providers: [RemoteProviderConfig]? = nil,
        logLevel: LogLevel? = nil,
        modelIdleTimeoutSeconds: Int? = nil,
        maxCachedModels: Int? = nil,
        maxConcurrentInferenceSlots: Int? = nil,
        maxInferenceQueueDepth: Int? = nil
    ) -> ServerConfig {
        ServerConfig(
            port: port ?? self.port,
            modelsDirectory: modelsDirectory ?? self.modelsDirectory,
            authToken: authToken ?? self.authToken,
            allowedOrigins: allowedOrigins ?? self.allowedOrigins,
            trustLoopback: trustLoopback ?? self.trustLoopback,
            listenHost: listenHost ?? self.listenHost,
            mcpEnabled: mcpEnabled ?? self.mcpEnabled,
            mcpServers: mcpServers ?? self.mcpServers,
            providers: providers ?? self.providers,
            logLevel: logLevel ?? self.logLevel,
            modelIdleTimeoutSeconds: modelIdleTimeoutSeconds ?? self.modelIdleTimeoutSeconds,
            maxCachedModels: maxCachedModels ?? self.maxCachedModels,
            maxConcurrentInferenceSlots: maxConcurrentInferenceSlots ?? self.maxConcurrentInferenceSlots,
            maxInferenceQueueDepth: maxInferenceQueueDepth ?? self.maxInferenceQueueDepth
        )
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.port = try container.decodeIfPresent(Int.self, forKey: .port) ?? Self.defaultPort
        self.modelsDirectory = try container.decodeIfPresent(String.self, forKey: .modelsDirectory) ?? Self.defaultModelsDirectory
        self.authToken = try container.decodeIfPresent(String.self, forKey: .authToken)
        self.allowedOrigins = try container.decodeIfPresent([String].self, forKey: .allowedOrigins) ?? ["*"]
        self.trustLoopback = try container.decodeIfPresent(Bool.self, forKey: .trustLoopback) ?? true
        self.listenHost = try container.decodeIfPresent(String.self, forKey: .listenHost) ?? "127.0.0.1"
        self.mcpEnabled = try container.decodeIfPresent(Bool.self, forKey: .mcpEnabled) ?? false
        self.mcpServers = try container.decodeIfPresent([MCPServerConfig].self, forKey: .mcpServers) ?? []
        self.providers = try container.decodeIfPresent([RemoteProviderConfig].self, forKey: .providers) ?? []
        self.logLevel = try container.decodeIfPresent(LogLevel.self, forKey: .logLevel) ?? .info
        self.modelIdleTimeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .modelIdleTimeoutSeconds) ?? 600
        self.maxCachedModels = try container.decodeIfPresent(Int.self, forKey: .maxCachedModels) ?? 2
        self.maxConcurrentInferenceSlots = max(1, try container.decodeIfPresent(Int.self, forKey: .maxConcurrentInferenceSlots) ?? 1)
        self.maxInferenceQueueDepth = max(0, try container.decodeIfPresent(Int.self, forKey: .maxInferenceQueueDepth) ?? 10)
    }

    public var localHost: String {
        listenHost == "0.0.0.0" ? "127.0.0.1" : listenHost
    }

    public func localURL(path: String) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = localHost
        components.port = port
        components.path = path
        return components.url
    }

    public static func load() -> Result<ServerConfig, Error> {
        load(from: configPath)
    }

    public static func load(from path: String) -> Result<ServerConfig, Error> {
        guard FileManager.default.fileExists(atPath: path),
              let data = FileManager.default.contents(atPath: path) else {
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
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().path
        if !FileManager.default.fileExists(atPath: dir) {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        let data = try JSONCoding.encode(self)
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}
