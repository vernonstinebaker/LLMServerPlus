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
                configuredMode: mode,
                discoveryEnabled: mode != .off,
                staticPeerCount: mode == .off ? 0 : 1,
                trustMode: .tofu,
                jacclAvailable: false,
                anyDistributedBackendAvailable: false,
                recommendedAction: "unused",
                notes: []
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
                configuredMode: .auto,
                discoveryEnabled: true,
                staticPeerCount: 1,
                trustMode: .tofu,
                jacclAvailable: false,
                anyDistributedBackendAvailable: false,
                recommendedAction: "keep local",
                notes: []
            ).executionReady == false
        )
    }
}
