import Foundation
import IkigaJSON

public struct ServerConfig: Codable, Sendable {
    public var port: Int
    public var modelsDirectory: String
    public var authToken: String?
    public var allowedOrigins: [String]
    public var trustLoopback: Bool
    public var mcpEnabled: Bool
    public var relayEnabled: Bool

    public static let defaultPort = 11434
    public static let defaultModelsDir = ("~/MLXModels" as NSString).expandingTildeInPath
    public static let configDir = ("~/.llmserverplus" as NSString).expandingTildeInPath
    public static let configPath = configDir + "/config.json"

    public init(
        port: Int = Self.defaultPort,
        modelsDirectory: String? = nil,
        authToken: String? = nil,
        allowedOrigins: [String] = ["*"],
        trustLoopback: Bool = true,
        mcpEnabled: Bool = false,
        relayEnabled: Bool = false
    ) {
        self.port = port
        self.modelsDirectory = modelsDirectory ?? Self.resolveModelsDirectory()
        self.authToken = authToken
        self.allowedOrigins = allowedOrigins
        self.trustLoopback = trustLoopback
        self.mcpEnabled = mcpEnabled
        self.relayEnabled = relayEnabled
    }

    public static func load() -> ServerConfig {
        let path = configPath
        guard FileManager.default.fileExists(atPath: path),
              let data = FileManager.default.contents(atPath: path) else {
            return ServerConfig()
        }
        let decoder = IkigaJSONDecoder()
        do {
            return try decoder.decode(ServerConfig.self, from: data)
        } catch {
            return ServerConfig()
        }
    }

    public func save() throws {
        let dir = Self.configDir
        if !FileManager.default.fileExists(atPath: dir) {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        let encoder = IkigaJSONEncoder()
        let data = try encoder.encode(self)
        try data.write(to: URL(fileURLWithPath: Self.configPath), options: .atomic)
    }

    private static func resolveModelsDirectory() -> String {
        if let envDir = ProcessInfo.processInfo.environment["LLM_MODELS_DIR"] {
            return (envDir as NSString).expandingTildeInPath
        }
        return defaultModelsDir
    }
}
