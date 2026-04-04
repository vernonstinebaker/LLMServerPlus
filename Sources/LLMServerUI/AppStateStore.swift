import Foundation
import LLMServerModels

public protocol AppStateStore: Sendable {
    var configFilePath: String { get }
    func loadConfig() throws -> ServerConfig
    func saveConfig(_ config: ServerConfig) throws
    func loadLaunchState() throws -> AppLaunchState
    func saveLaunchState(_ state: AppLaunchState) throws
}

public struct FileAppStateStore: AppStateStore {
    public init() {}

    public var configFilePath: String {
        ServerConfig.configPath
    }

    public func loadConfig() throws -> ServerConfig {
        try ServerConfig.load().get()
    }

    public func saveConfig(_ config: ServerConfig) throws {
        try config.save()
    }

    public func loadLaunchState() throws -> AppLaunchState {
        let path = Self.launchStatePath
        guard
            FileManager.default.fileExists(atPath: path),
            let data = FileManager.default.contents(atPath: path) else
        {
            return AppLaunchState()
        }
        return try JSONCoding.decode(AppLaunchState.self, from: data)
    }

    public func saveLaunchState(_ state: AppLaunchState) throws {
        let path = Self.launchStatePath
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent().path
        if !FileManager.default.fileExists(atPath: directory) {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        }
        let data = try JSONCoding.encode(state)
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    public static var launchStatePath: String {
        ServerConfig.configDirectory + "/app-state.json"
    }
}
