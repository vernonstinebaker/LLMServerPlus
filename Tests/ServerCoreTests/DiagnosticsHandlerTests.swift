import Foundation
import LLMServerModels
import NIOHTTP1
@testable import ServerCore
import Testing

struct DiagnosticsHandlerTests {
    @Test("handleCacheStats returns ok with encoded stats")
    func handleCacheStatsReturnsOk() async throws {
        let stats = PrefixCacheStats(
            hits: 7,
            misses: 3,
            warmups: 2,
            invalidations: 1,
            sessionCacheHits: 4,
            sessionCacheMisses: 2,
            prefixCacheHits: 3,
            prefixCacheMisses: 1
        )
        let handler = DiagnosticsHandler(
            statsProvider: { stats },
            runtimeProvider: {
                LocalRuntimeDiagnostics(
                    backendIdentifier: "mlx",
                    streamMode: .scopedNewStream,
                    appliedWiredLimitMB: nil
                )
            },
            distributedProvider: {
                DistributedInferenceDiagnostics(
                    configuredMode: .off,
                    effectiveMode: "local-only",
                    discoveryEnabled: false,
                    staticPeerCount: 0,
                    trustMode: .tofu,
                    jacclAvailable: false,
                    anyDistributedBackendAvailable: false,
                    executionReady: false,
                    recommendedAction: "disabled",
                    notes: []
                )
            },
            modelsProvider: { ModelsDiagnostics(models: [], activeModelID: nil) },
            memoryProvider: {
                MemoryDiagnostics(physicalMemoryBytes: 1, mlxMemoryCacheLimitBytes: nil, appliedWiredLimitMB: nil)
            },
            benchmarksProvider: { .noResult }
        )
        let (status, body) = await handler.handleCacheStats()
        #expect(status == .ok)
        let data = try #require(body.data(using: .utf8))
        let decoded = try JSONDecoder().decode(PrefixCacheStats.self, from: data)
        #expect(decoded.hits == 7)
        #expect(decoded.misses == 3)
        #expect(decoded.warmups == 2)
        #expect(decoded.invalidations == 1)
        #expect(decoded.sessionCacheHits == 4)
        #expect(decoded.sessionCacheMisses == 2)
        #expect(decoded.prefixCacheHits == 3)
        #expect(decoded.prefixCacheMisses == 1)
    }

    @Test("handleCacheStats with zero stats returns all zeros")
    func handleCacheStatsZeroStats() async throws {
        let handler = DiagnosticsHandler(
            statsProvider: { PrefixCacheStats() },
            runtimeProvider: {
                LocalRuntimeDiagnostics(
                    backendIdentifier: "mlx",
                    streamMode: .scopedNewStream,
                    appliedWiredLimitMB: nil
                )
            },
            distributedProvider: {
                DistributedInferenceDiagnostics(
                    configuredMode: .off,
                    effectiveMode: "local-only",
                    discoveryEnabled: false,
                    staticPeerCount: 0,
                    trustMode: .tofu,
                    jacclAvailable: false,
                    anyDistributedBackendAvailable: false,
                    executionReady: false,
                    recommendedAction: "disabled",
                    notes: []
                )
            },
            modelsProvider: { ModelsDiagnostics(models: [], activeModelID: nil) },
            memoryProvider: {
                MemoryDiagnostics(physicalMemoryBytes: 1, mlxMemoryCacheLimitBytes: nil, appliedWiredLimitMB: nil)
            },
            benchmarksProvider: { .noResult }
        )
        let (status, body) = await handler.handleCacheStats()
        #expect(status == .ok)
        let data = try #require(body.data(using: .utf8))
        let decoded = try JSONDecoder().decode(PrefixCacheStats.self, from: data)
        #expect(decoded == PrefixCacheStats())
    }

    @Test("handleDistributedDiagnostics returns encoded diagnostics")
    func handleDistributedDiagnosticsReturnsOk() async throws {
        let diagnostics = DistributedInferenceDiagnostics(
            configuredMode: .auto,
            effectiveMode: "evaluation-only",
            discoveryEnabled: true,
            staticPeerCount: 2,
            trustMode: .allowlist,
            jacclAvailable: true,
            anyDistributedBackendAvailable: true,
            executionReady: false,
            recommendedAction: "evaluate",
            notes: ["note"]
        )
        let handler = DiagnosticsHandler(
            statsProvider: { PrefixCacheStats() },
            runtimeProvider: {
                LocalRuntimeDiagnostics(
                    backendIdentifier: "mlx",
                    streamMode: .scopedNewStream,
                    appliedWiredLimitMB: nil
                )
            },
            distributedProvider: { diagnostics },
            modelsProvider: { ModelsDiagnostics(models: [], activeModelID: nil) },
            memoryProvider: {
                MemoryDiagnostics(physicalMemoryBytes: 1, mlxMemoryCacheLimitBytes: nil, appliedWiredLimitMB: nil)
            },
            benchmarksProvider: { .noResult }
        )
        let (status, body) = await handler.handleDistributedDiagnostics()
        #expect(status == .ok)
        let data = try #require(body.data(using: .utf8))
        let decoded = try JSONDecoder().decode(DistributedInferenceDiagnostics.self, from: data)
        #expect(decoded == diagnostics)
    }

    @Test("handleRuntimeDiagnostics returns encoded runtime diagnostics")
    func handleRuntimeDiagnosticsReturnsOk() async throws {
        let diagnostics = LocalRuntimeDiagnostics(
            backendIdentifier: "mlx",
            streamMode: .threadDefaultStream,
            appliedWiredLimitMB: 4096,
            speculativeProfile: .ddtree,
            speculativeActive: true,
            activeDraftStrategy: "ddtree",
            activeDrafterPath: "/models/org/drafter"
        )
        let handler = DiagnosticsHandler(
            statsProvider: { PrefixCacheStats() },
            runtimeProvider: { diagnostics },
            distributedProvider: {
                DistributedInferenceDiagnostics(
                    configuredMode: .off,
                    effectiveMode: "local-only",
                    discoveryEnabled: false,
                    staticPeerCount: 0,
                    trustMode: .tofu,
                    jacclAvailable: false,
                    anyDistributedBackendAvailable: false,
                    executionReady: false,
                    recommendedAction: "disabled",
                    notes: []
                )
            },
            modelsProvider: { ModelsDiagnostics(models: [], activeModelID: nil) },
            memoryProvider: {
                MemoryDiagnostics(physicalMemoryBytes: 1, mlxMemoryCacheLimitBytes: nil, appliedWiredLimitMB: nil)
            },
            benchmarksProvider: { .noResult }
        )
        let (status, body) = await handler.handleRuntimeDiagnostics()
        #expect(status == .ok)
        let data = try #require(body.data(using: .utf8))
        let decoded = try JSONDecoder().decode(LocalRuntimeDiagnostics.self, from: data)
        #expect(decoded == diagnostics)
        #expect(decoded.speculativeActive)
        #expect(decoded.activeDraftStrategy == "ddtree")
        #expect(decoded.lastGenerationStats == nil)
        #expect(decoded.speculativeBlockSize == 4)
    }

    @Test("handleRuntimeDiagnostics encodes last generation stats")
    func handleRuntimeDiagnosticsEncodesLastGenerationStats() async throws {
        let stats = GenerationRuntimeStats(
            decodeTokensPerSecond: 33,
            acceptedDraftTokens: 9,
            acceptanceRate: 0.5,
            blockSize: 4
        )
        let diagnostics = LocalRuntimeDiagnostics(
            backendIdentifier: "mlx",
            streamMode: .scopedNewStream,
            appliedWiredLimitMB: nil,
            lastGenerationStats: stats,
            speculativeBlockSize: 8
        )
        let handler = DiagnosticsHandler(
            statsProvider: { PrefixCacheStats() },
            runtimeProvider: { diagnostics },
            distributedProvider: {
                DistributedInferenceDiagnostics(
                    configuredMode: .off,
                    effectiveMode: "local-only",
                    discoveryEnabled: false,
                    staticPeerCount: 0,
                    trustMode: .tofu,
                    jacclAvailable: false,
                    anyDistributedBackendAvailable: false,
                    executionReady: false,
                    recommendedAction: "disabled",
                    notes: []
                )
            },
            modelsProvider: { ModelsDiagnostics(models: [], activeModelID: nil) },
            memoryProvider: {
                MemoryDiagnostics(physicalMemoryBytes: 1, mlxMemoryCacheLimitBytes: nil, appliedWiredLimitMB: nil)
            },
            benchmarksProvider: { .noResult }
        )
        let (_, body) = await handler.handleRuntimeDiagnostics()
        let data = try #require(body.data(using: .utf8))
        let decoded = try JSONDecoder().decode(LocalRuntimeDiagnostics.self, from: data)
        #expect(decoded.lastGenerationStats == stats)
        #expect(decoded.speculativeBlockSize == 8)
    }

    @Test("new diagnostics handlers encode injected values")
    func newDiagnosticsHandlersEncodeInjectedValues() async throws {
        let model = ModelInfo(id: "org/model", name: "model", path: "/models/model", sizeBytes: 1)
        let handler = DiagnosticsHandler(
            statsProvider: { PrefixCacheStats() },
            runtimeProvider: {
                LocalRuntimeDiagnostics(
                    backendIdentifier: "mlx",
                    streamMode: .scopedNewStream,
                    appliedWiredLimitMB: nil
                )
            },
            distributedProvider: {
                DistributedInferenceDiagnostics(
                    configuredMode: .off,
                    effectiveMode: "local-only",
                    discoveryEnabled: false,
                    staticPeerCount: 0,
                    trustMode: .tofu,
                    jacclAvailable: false,
                    anyDistributedBackendAvailable: false,
                    executionReady: false,
                    recommendedAction: "disabled",
                    notes: []
                )
            },
            modelsProvider: { ModelsDiagnostics(models: [model], activeModelID: model.id) },
            memoryProvider: {
                MemoryDiagnostics(physicalMemoryBytes: 100, mlxMemoryCacheLimitBytes: 50, appliedWiredLimitMB: 10)
            },
            benchmarksProvider: { .noResult }
        )

        let (_, modelsBody) = await handler.handleModelsDiagnostics()
        let (_, memoryBody) = await handler.handleMemoryDiagnostics()
        let (_, benchmarksBody) = await handler.handleBenchmarkDiagnostics()

        #expect(try JSONCoding.decode(ModelsDiagnostics.self, from: #require(modelsBody.data(using: .utf8))).models[0]
            .status == .active)
        #expect(try JSONCoding.decode(MemoryDiagnostics.self, from: #require(memoryBody.data(using: .utf8)))
            .mlxMemoryCacheLimitBytes == 50)
        #expect(try JSONCoding.decode(BenchmarkDiagnostics.self, from: #require(benchmarksBody.data(using: .utf8)))
            .status == .noResult)
    }
}
