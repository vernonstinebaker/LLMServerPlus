import Foundation
import LLMServerModels
import NIOHTTP1

struct LifecycleHandler {
    private let shutdownClosure: @Sendable () async -> Void
    private let reloadClosure: @Sendable () async throws -> Void

    init(
        shutdown: @escaping @Sendable () async -> Void,
        reload: @escaping @Sendable () async throws -> Void
    ) {
        shutdownClosure = shutdown
        reloadClosure = reload
    }

    func handleShutdown() async -> (HTTPResponseStatus, String) {
        await shutdownClosure()
        return (.ok, #"{"status":"shutting_down"}"#)
    }

    func handleReload() async -> (HTTPResponseStatus, String) {
        do {
            try await reloadClosure()
            return (.ok, #"{"status":"reloaded"}"#)
        } catch {
            return (.internalServerError, #"{"error":"reload failed: \#(String(describing: error))"}"#)
        }
    }
}
