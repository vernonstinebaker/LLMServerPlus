import Foundation
@testable import Inference
import MLX
import Testing

@Suite("PrismHadamardWeightNamespace")
struct PrismHadamardWeightNamespaceTests {
    @Test("strip keeps only namespaced text tensors")
    func stripFilters() throws {
        let weights: [String: MLXArray] = [
            "language_model.model.layers.0.mlp.up_proj.weight": MLXArray([1.0]),
            "language_model.lm_head.weight": MLXArray([2.0]),
            "language_model.model.embed_tokens.signs": MLXArray([1.0]),
            "language_model.vision_tower.blocks.0.weight": MLXArray([3.0]),
            "model.already.stripped": MLXArray([4.0])
        ]
        let stripped = try PrismHadamardWeightNamespace.stripCheckpointNamespace(weights)
        #expect(stripped.count == 3)
        #expect(stripped["model.layers.0.mlp.up_proj.weight"] != nil)
        #expect(stripped["lm_head.weight"] != nil)
        #expect(stripped["model.embed_tokens.signs"] != nil)
        #expect(stripped["vision_tower.blocks.0.weight"] == nil)
    }

    @Test("strip with no namespaced tensors throws")
    func stripEmptyThrows() {
        #expect(throws: PrismHadamardError.self) {
            try PrismHadamardWeightNamespace.stripCheckpointNamespace([
                "model.x": MLXArray([1.0])
            ])
        }
    }

    @Test("wrapper prefix is applied and stable")
    func prefixRoundTrip() throws {
        let weights: [String: MLXArray] = [
            "language_model.model.norm.weight": MLXArray([1.0])
        ]
        let stripped = try PrismHadamardWeightNamespace.stripCheckpointNamespace(weights)
        let prefixed = PrismHadamardWeightNamespace.applyWrapperPrefix(stripped)
        #expect(prefixed["\(PrismHadamardWeightNamespace.wrapperModuleKey).model.norm.weight"] != nil)
    }
}
