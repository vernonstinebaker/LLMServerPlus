import Foundation
import LLMServerModels
import NIOHTTP1

struct DiagnosticsHandler {
    private let statsProvider: @Sendable () async -> PrefixCacheStats
    private let runtimeProvider: @Sendable () async -> LocalRuntimeDiagnostics
    private let distributedProvider: @Sendable () async -> DistributedInferenceDiagnostics
    private let modelsProvider: @Sendable () async -> ModelsDiagnostics
    private let memoryProvider: @Sendable () async -> MemoryDiagnostics
    private let benchmarksProvider: @Sendable () async -> BenchmarkDiagnostics

    init(
        statsProvider: @escaping @Sendable () async -> PrefixCacheStats,
        runtimeProvider: @escaping @Sendable () async -> LocalRuntimeDiagnostics,
        distributedProvider: @escaping @Sendable () async -> DistributedInferenceDiagnostics,
        modelsProvider: @escaping @Sendable () async -> ModelsDiagnostics,
        memoryProvider: @escaping @Sendable () async -> MemoryDiagnostics,
        benchmarksProvider: @escaping @Sendable () async -> BenchmarkDiagnostics
    ) {
        self.statsProvider = statsProvider
        self.runtimeProvider = runtimeProvider
        self.distributedProvider = distributedProvider
        self.modelsProvider = modelsProvider
        self.memoryProvider = memoryProvider
        self.benchmarksProvider = benchmarksProvider
    }

    func handleCacheStats() async -> (HTTPResponseStatus, String) {
        let stats = await statsProvider()
        guard let json = try? JSONCoding.encodeString(stats) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }

    func handleRuntimeDiagnostics() async -> (HTTPResponseStatus, String) {
        let diagnostics = await runtimeProvider()
        guard let json = try? JSONCoding.encodeString(diagnostics) else {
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

    func handleModelsDiagnostics() async -> (HTTPResponseStatus, String) {
        await encode(modelsProvider())
    }

    func handleMemoryDiagnostics() async -> (HTTPResponseStatus, String) {
        await encode(memoryProvider())
    }

    func handleBenchmarkDiagnostics() async -> (HTTPResponseStatus, String) {
        await encode(benchmarksProvider())
    }

    private func encode(_ value: some Encodable) -> (HTTPResponseStatus, String) {
        guard let json = try? JSONCoding.encodeString(value) else {
            return (.internalServerError, #"{"error":"encoding failed"}"#)
        }
        return (.ok, json)
    }
}
