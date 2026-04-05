import Foundation
import LLMServerModels
import NIOHTTP1

struct DiagnosticsHandler {
    private let statsProvider: @Sendable () async -> PrefixCacheStats

    init(statsProvider: @escaping @Sendable () async -> PrefixCacheStats) {
        self.statsProvider = statsProvider
    }

    func handleCacheStats() async -> (HTTPResponseStatus, String) {
        let stats = await statsProvider()
        guard let json = try? JSONCoding.encodeString(stats) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }
}
