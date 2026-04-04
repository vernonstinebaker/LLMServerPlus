import Foundation
import LLMServerModels
import NIOHTTP1

struct LifecycleHandler {
    private let shutdownClosure: @Sendable () async -> Void
    private let reloadClosure: @Sendable (ServerConfig) async -> ServerConfig

    init(
        shutdown: @escaping @Sendable () async -> Void,
        reload: @escaping @Sendable (ServerConfig) async -> ServerConfig
    ) {
        shutdownClosure = shutdown
        reloadClosure = reload
    }

    func handleShutdown() async -> (HTTPResponseStatus, String) {
        await shutdownClosure()
        return (.ok, #"{"status":"shutting_down"}"#)
    }

    func handleReload(currentConfig: ServerConfig) async -> (HTTPResponseStatus, String) {
        _ = await reloadClosure(currentConfig)
        return (.ok, #"{"status":"reloaded"}"#)
    }
}
