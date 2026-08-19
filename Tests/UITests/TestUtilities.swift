import Foundation
import LLMServerModels
import LLMServerUI

enum TestModelFixture {
    static func writeValidModel(at directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: directory.appendingPathComponent("config.json"))
        try Data("{}".utf8).write(to: directory.appendingPathComponent("tokenizer.json"))
        try Data([0]).write(to: directory.appendingPathComponent("model.safetensors"))
    }
}

final class InMemoryAppStateStore: AppStateStore, @unchecked Sendable {
    private var config: ServerConfig
    private var launchState: AppLaunchState
    let configFilePath: String

    init(
        config: ServerConfig = ServerConfig(),
        launchState: AppLaunchState = AppLaunchState(),
        configFilePath: String = NSTemporaryDirectory() + "test-config.json"
    ) {
        self.config = config
        self.launchState = launchState
        self.configFilePath = configFilePath
    }

    func loadConfig() throws -> ServerConfig {
        config
    }

    func saveConfig(_ config: ServerConfig) throws {
        self.config = config
    }

    func loadLaunchState() throws -> AppLaunchState {
        launchState
    }

    func saveLaunchState(_ state: AppLaunchState) throws {
        launchState = state
    }
}
