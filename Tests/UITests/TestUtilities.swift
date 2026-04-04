import Foundation
import LLMServerModels
import LLMServerUI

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
