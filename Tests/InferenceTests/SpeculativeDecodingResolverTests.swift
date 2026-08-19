import Foundation
import Inference
import LLMServerModels
import Testing

struct SpeculativeDecodingResolverTests {
    @Test("draftModelCandidates filters injected listing without scanning disk")
    func draftModelCandidatesFiltersListing() {
        let listing = [
            ModelInfo(
                id: "org/target-draft",
                name: "target-draft",
                path: "/models/org/target-draft",
                sizeBytes: 1
            ),
            ModelInfo(
                id: "org/other",
                name: "other",
                path: "/models/org/other",
                sizeBytes: 1
            )
        ]
        let discovery = ModelDiscovery()
        let candidates = discovery.draftModelCandidates(
            for: "org/target",
            at: "/models",
            listing: listing
        )
        #expect(candidates == ["org/target-draft"])
    }
}
