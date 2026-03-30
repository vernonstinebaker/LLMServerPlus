import Foundation
import NIOHTTP1
import LLMServerModels

struct SettingsHandler {
    private let currentConfig: @Sendable () -> ServerConfig
    private let mutate: @Sendable (ServerConfig) async throws -> ServerConfig

    init(
        currentConfig: @escaping @Sendable () -> ServerConfig,
        mutate: @escaping @Sendable (ServerConfig) async throws -> ServerConfig
    ) {
        self.currentConfig = currentConfig
        self.mutate = mutate
    }

    func handleGet() async -> (HTTPResponseStatus, String) {
        let config = currentConfig()
        let dto = SettingsDTO(from: config)
        guard let data = try? JSONCoding.encode(dto),
              let json = String(data: data, encoding: .utf8) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handlePut(body: Data?) async -> (HTTPResponseStatus, String) {
        guard let body else {
            return (.badRequest, #"{"error":"missing body"}"#)
        }
        guard let dto = try? JSONCoding.decode(SettingsDTO.self, from: body) else {
            return (.badRequest, #"{"error":"invalid JSON"}"#)
        }
        let config = currentConfig()
        let updated = dto.apply(to: config)
        guard let result = try? await mutate(updated) else {
            return (.internalServerError, #"{"error":"mutation failed"}"#)
        }
        let resultDTO = SettingsDTO(from: result)
        guard let data = try? JSONCoding.encode(resultDTO),
              let json = String(data: data, encoding: .utf8) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handlePatch(body: Data?) async -> (HTTPResponseStatus, String) {
        guard let body else {
            return (.badRequest, #"{"error":"missing body"}"#)
        }
        guard let patch = try? JSONCoding.decode(SettingsPatchDTO.self, from: body) else {
            return (.badRequest, #"{"error":"invalid JSON"}"#)
        }
        let config = currentConfig()
        let updated = patch.apply(to: config)
        guard let result = try? await mutate(updated) else {
            return (.internalServerError, #"{"error":"mutation failed"}"#)
        }
        let resultDTO = SettingsDTO(from: result)
        guard let data = try? JSONCoding.encode(resultDTO),
              let json = String(data: data, encoding: .utf8) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }
}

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

    private enum CodingKeys: String, CodingKey {
        case port, modelsDirectory, authToken, allowedOrigins, trustLoopback, listenHost, mcpEnabled, relayEnabled, logLevel, modelIdleTimeoutSeconds, maxCachedModels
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
            maxCachedModels: maxCachedModels
        )
    }
}

struct SettingsPatchDTO: Codable {
    var port: Int?
    var modelsDirectory: String?
    var authToken: String??
    var allowedOrigins: [String]?
    var trustLoopback: Bool?
    var listenHost: String?
    var mcpEnabled: Bool?
    var relayEnabled: Bool?
    var logLevel: LogLevel?
    var modelIdleTimeoutSeconds: Int?
    var maxCachedModels: Int?

    private enum CodingKeys: String, CodingKey {
        case port, modelsDirectory, authToken, allowedOrigins, trustLoopback, listenHost, mcpEnabled, relayEnabled, logLevel, modelIdleTimeoutSeconds, maxCachedModels
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        port = try c.decodeIfPresent(Int.self, forKey: .port)
        modelsDirectory = try c.decodeIfPresent(String.self, forKey: .modelsDirectory)
        allowedOrigins = try c.decodeIfPresent([String].self, forKey: .allowedOrigins)
        trustLoopback = try c.decodeIfPresent(Bool.self, forKey: .trustLoopback)
        listenHost = try c.decodeIfPresent(String.self, forKey: .listenHost)
        mcpEnabled = try c.decodeIfPresent(Bool.self, forKey: .mcpEnabled)
        relayEnabled = try c.decodeIfPresent(Bool.self, forKey: .relayEnabled)
        logLevel = try c.decodeIfPresent(LogLevel.self, forKey: .logLevel)
        modelIdleTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .modelIdleTimeoutSeconds)
        maxCachedModels = try c.decodeIfPresent(Int.self, forKey: .maxCachedModels)
        if c.contains(.authToken) {
            authToken = try c.decodeIfPresent(String.self, forKey: .authToken)
        } else {
            authToken = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(port, forKey: .port)
        try c.encodeIfPresent(modelsDirectory, forKey: .modelsDirectory)
        try c.encodeIfPresent(allowedOrigins, forKey: .allowedOrigins)
        try c.encodeIfPresent(trustLoopback, forKey: .trustLoopback)
        try c.encodeIfPresent(listenHost, forKey: .listenHost)
        try c.encodeIfPresent(mcpEnabled, forKey: .mcpEnabled)
        try c.encodeIfPresent(relayEnabled, forKey: .relayEnabled)
        try c.encodeIfPresent(logLevel, forKey: .logLevel)
        try c.encodeIfPresent(modelIdleTimeoutSeconds, forKey: .modelIdleTimeoutSeconds)
        try c.encodeIfPresent(maxCachedModels, forKey: .maxCachedModels)
    }

    func apply(to config: ServerConfig) -> ServerConfig {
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
            maxCachedModels: maxCachedModels
        )
    }
}
