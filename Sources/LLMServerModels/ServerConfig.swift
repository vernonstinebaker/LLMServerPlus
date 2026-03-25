import Foundation

public struct ServerConfig: Codable, Sendable {
    public let port: Int
    public let modelsDirectory: String
    public let authToken: String?
    public let allowedOrigins: [String]
    public let trustLoopback: Bool
    public let mcpEnabled: Bool
    public let relayEnabled: Bool
    public let providers: [RemoteProviderConfig]

    public static let defaultPort = 11434

    public static var defaultModelsDirectory: String {
        if let envDir = ProcessInfo.processInfo.environment["LLM_MODELS_DIR"] {
            return (envDir as NSString).expandingTildeInPath
        }
        return ("~/MLXModels" as NSString).expandingTildeInPath
    }

    public static var configDirectory: String {
        ("~/.llmserverplus" as NSString).expandingTildeInPath
    }

    public static var configPath: String {
        configDirectory + "/config.json"
    }

    public init(
        port: Int = defaultPort,
        modelsDirectory: String? = nil,
        authToken: String? = nil,
        allowedOrigins: [String] = ["*"],
        trustLoopback: Bool = true,
        mcpEnabled: Bool = false,
        relayEnabled: Bool = false,
        providers: [RemoteProviderConfig] = []
    ) {
        self.port = port
        self.modelsDirectory = modelsDirectory ?? Self.defaultModelsDirectory
        self.authToken = authToken
        self.allowedOrigins = allowedOrigins
        self.trustLoopback = trustLoopback
        self.mcpEnabled = mcpEnabled
        self.relayEnabled = relayEnabled
        self.providers = providers
    }

    public func with(
        port: Int? = nil,
        modelsDirectory: String? = nil,
        authToken: String?? = nil,
        allowedOrigins: [String]? = nil,
        trustLoopback: Bool? = nil,
        mcpEnabled: Bool? = nil,
        relayEnabled: Bool? = nil,
        providers: [RemoteProviderConfig]? = nil
    ) -> ServerConfig {
        ServerConfig(
            port: port ?? self.port,
            modelsDirectory: modelsDirectory ?? self.modelsDirectory,
            authToken: authToken ?? self.authToken,
            allowedOrigins: allowedOrigins ?? self.allowedOrigins,
            trustLoopback: trustLoopback ?? self.trustLoopback,
            mcpEnabled: mcpEnabled ?? self.mcpEnabled,
            relayEnabled: relayEnabled ?? self.relayEnabled,
            providers: providers ?? self.providers
        )
    }

    public static func load() -> Result<ServerConfig, Error> {
        let path = configPath
        guard FileManager.default.fileExists(atPath: path),
              let data = FileManager.default.contents(atPath: path) else {
            return .success(ServerConfig())
        }
        do {
            let config = try JSONDecoder().decode(ServerConfig.self, from: data)
            return .success(config)
        } catch {
            return .failure(error)
        }
    }

    public func save() throws {
        let dir = Self.configDirectory
        if !FileManager.default.fileExists(atPath: dir) {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: URL(fileURLWithPath: Self.configPath), options: .atomic)
    }
}
