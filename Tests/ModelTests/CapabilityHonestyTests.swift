import Foundation
import LLMServerModels
import Testing

struct CapabilityHonestyTests {
    @Test("default model capabilities do not claim Foundation Models or Core AI")
    func defaultCapabilitiesAreNotFoundationOrCoreAI() throws {
        let capabilities = ModelCapabilities()
        #expect(capabilities.foundationModelsEligible == false)
        #expect(capabilities.coreAIEligible == false)

        let data = try JSONCoding.encode(capabilities)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains(#""foundation_models_eligible":false"#))
        #expect(json.contains(#""core_ai_eligible":false"#))
    }

    @Test("evaluation-only distributed diagnostics never report executionReady")
    func evaluationOnlyDiagnosticsNeverReportReady() {
        for mode in DistributedInferenceMode.allCases {
            let diagnostics = DistributedInferenceDiagnostics.evaluationOnly(
                config: DistributedInferenceConfig(
                    mode: mode,
                    discoveryEnabled: mode != .off,
                    trustMode: .tofu,
                    staticPeers: mode == .off ? [] : [DistributedStaticPeer(host: "127.0.0.1", port: 5801)]
                ),
                jacclAvailable: false,
                anyDistributedBackendAvailable: false,
                recommendedAction: "unused"
            )
            #expect(diagnostics.executionReady == false)
            if mode == .off {
                #expect(diagnostics.effectiveMode == "local-only")
            } else {
                #expect(diagnostics.effectiveMode == "evaluation-only")
            }
        }
    }

    @Test("executionReady remains a public Codable field")
    func executionReadyFieldIsPreserved() throws {
        let diagnostics = DistributedInferenceDiagnostics(
            configuredMode: .auto,
            effectiveMode: "evaluation-only",
            discoveryEnabled: true,
            staticPeerCount: 1,
            trustMode: .tofu,
            jacclAvailable: false,
            anyDistributedBackendAvailable: false,
            executionReady: true,
            recommendedAction: "do not ship this",
            notes: []
        )
        let decoded = try JSONCoding.decode(
            DistributedInferenceDiagnostics.self,
            from: JSONCoding.encode(diagnostics)
        )
        #expect(decoded.executionReady == true)
        #expect(
            DistributedInferenceDiagnostics.evaluationOnly(
                config: DistributedInferenceConfig(
                    mode: .auto,
                    discoveryEnabled: true,
                    trustMode: .tofu,
                    staticPeers: [DistributedStaticPeer(host: "127.0.0.1", port: 5801)]
                ),
                jacclAvailable: false,
                anyDistributedBackendAvailable: false,
                recommendedAction: "keep local"
            ).executionReady == false
        )
    }
}
