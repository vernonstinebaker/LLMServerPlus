import Foundation
import LLMServerModels
import LLMServerUI

final class InMemoryAppStateStore: AppStateStore, @unchecked Sendable {
    private var config: ServerConfig
    private var launchState: AppLaunchState

    init(config: ServerConfig = ServerConfig(), launchState: AppLaunchState = AppLaunchState()) {
        self.config = config
        self.launchState = launchState
    }

    func loadConfig() throws -> ServerConfig { config }
    func saveConfig(_ config: ServerConfig) throws { self.config = config }
    func loadLaunchState() throws -> AppLaunchState { launchState }
    func saveLaunchState(_ state: AppLaunchState) throws { self.launchState = state }
}
