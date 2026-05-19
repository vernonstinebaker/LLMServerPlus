import Foundation
import LLMServerModels
import NIOHTTP1

struct DiagnosticsHandler {
    private let statsProvider: @Sendable () async -> PrefixCacheStats
    private let distributedProvider: @Sendable () async -> DistributedInferenceDiagnostics

    init(
        statsProvider: @escaping @Sendable () async -> PrefixCacheStats,
        distributedProvider: @escaping @Sendable () async -> DistributedInferenceDiagnostics
    ) {
        self.statsProvider = statsProvider
        self.distributedProvider = distributedProvider
    }

    func handleCacheStats() async -> (HTTPResponseStatus, String) {
        let stats = await statsProvider()
        guard let json = try? JSONCoding.encodeString(stats) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleDistributedDiagnostics() async -> (HTTPResponseStatus, String) {
        let diagnostics = await distributedProvider()
        guard let json = try? JSONCoding.encodeString(diagnostics) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }
}
