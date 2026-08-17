import Foundation
import Inference
import Testing

struct StandaloneMTPDrafterLoaderTests {
    @Test("unprefixed sidecar keys are nested under mtp")
    func prefixesUnprefixedSidecarKeys() {
        let keys = ["norm.weight", "fc.weight", "layers.0.mlp.up_proj.weight"]
        #expect(
            StandaloneMTPDrafterLoader.prefixedKeys(keys)
                == ["mtp.norm.weight", "mtp.fc.weight", "mtp.layers.0.mlp.up_proj.weight"]
        )
    }

    @Test("in-checkpoint mtp keys are left unchanged")
    func leavesPrefixedKeysUnchanged() {
        let keys = ["mtp.norm.weight", "mtp.fc.weight"]
        #expect(StandaloneMTPDrafterLoader.prefixedKeys(keys) == keys)
    }
}
