import Foundation
import LLMServerModels
import Testing

struct DiagnosticsModelsTests {
    @Test("diagnostics models round-trip through Codable")
    func diagnosticsModelsRoundTrip() throws {
        let model = ModelInfo(
            id: "org/model",
            name: "model",
            path: "/models/model",
            sizeBytes: 100,
            capabilities: .init(unsupportedReason: "unsupported loader")
        )
        let models = ModelsDiagnostics(models: [model], activeModelID: model.id)
        let memory = MemoryDiagnostics(
            physicalMemoryBytes: 1000,
            mlxMemoryCacheLimitBytes: 500,
            appliedWiredLimitMB: 100
        )
        let benchmark = try JSONCoding.decode(
            BenchmarkDiagnostics.self,
            from: Data(
                #"{"status":"available","latest":{"modelID":"org/model","backendIdentifier":"mlx","recordedAt":0,"timeToFirstTokenMilliseconds":12,"promptTokensPerSecond":34,"decodeTokensPerSecond":56,"peakMemoryBytes":789,"cacheStats":{"hits":1,"misses":2}},"message":"Recorded by the server."}"#
                    .utf8
            )
        )

        #expect(try JSONCoding.decode(ModelsDiagnostics.self, from: JSONCoding.encode(models)) == models)
        #expect(try JSONCoding.decode(MemoryDiagnostics.self, from: JSONCoding.encode(memory)) == memory)
        #expect(try JSONCoding.decode(BenchmarkDiagnostics.self, from: JSONCoding.encode(benchmark)) == benchmark)
    }

    @Test("models diagnostics reports active before unsupported status")
    func modelsDiagnosticsPrioritizesActiveStatus() {
        let model = ModelInfo(
            id: "org/model",
            name: "model",
            path: "/models/model",
            sizeBytes: 100,
            capabilities: .init(unsupportedReason: "unsupported loader")
        )
        let diagnostics = ModelsDiagnostics(models: [model], activeModelID: model.id)

        #expect(diagnostics.models[0].status == .active)
    }

    @Test("cache diagnostics decodes responses from prior servers")
    func cacheDiagnosticsBackwardCompatibility() throws {
        let data = Data(#"{"hits":1,"misses":2,"warmups":3,"invalidations":4}"#.utf8)
        let stats = try JSONCoding.decode(PrefixCacheStats.self, from: data)

        #expect(stats.hits == 1)
        #expect(stats.availability == .limited)
        #expect(stats.limitation.contains("no cache hit rate"))
    }

    @Test("runtime diagnostics decodes prior endpoint responses")
    func runtimeDiagnosticsBackwardCompatibility() throws {
        let data = Data(
            #"{"backendIdentifier":"mlx","streamMode":"scoped_new_stream","appliedWiredLimitMB":null}"#
                .utf8
        )
        let diagnostics = try JSONCoding.decode(LocalRuntimeDiagnostics.self, from: data)

        #expect(diagnostics.runtimeProfile == .balanced)
        #expect(diagnostics.queueStatus.queueCapacity == 0)
        #expect(diagnostics.cacheStats.availability == .limited)
        #expect(diagnostics.rollingLatency == nil)
        #expect(diagnostics.lastGenerationStats == nil)
        #expect(diagnostics.speculativeBlockSize == 4)
    }
}
