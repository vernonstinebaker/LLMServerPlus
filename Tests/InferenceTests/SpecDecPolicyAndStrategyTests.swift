import Foundation
import LLMServerModels
import MLXLMCommon
@testable import Inference
import Testing

/// Unit coverage for the verifier-state policy mapping and the draft-strategy
/// metadata that drives DFlash/DDTree/MTP routing decisions.
@Suite("SpecDec policy and strategy metadata")
struct SpecDecPolicyAndStrategyTests {

    @Test("verifier mode mapping covers the reference aliases")
    func verifierModeMapping() {
        typealias Policy = NativeMTPVerifierStatePolicy
        // Empty/unset falls back to the fast lazy default; only unknown
        // strings escalate to strict.
        #expect(Policy.mode(for: nil) == .lazyRepair)
        #expect(Policy.mode(for: "") == .lazyRepair)
        #expect(Policy.mode(for: "nonsense") == .strictCapture)
        // Reference alias families.
        #expect(Policy.mode(for: "chunk_repair") == .captureCommit)
        #expect(Policy.mode(for: "chunk_fast") == .captureCommit)
        #expect(Policy.mode(for: "capture_commit") == .captureCommit)
        #expect(Policy.mode(for: "lazy_repair") == .lazyRepair)
        #expect(Policy.mode(for: "lazy") == .lazyRepair)
        #expect(Policy.mode(for: "input_capture") == .inputCapture)
        #expect(Policy.mode(for: "verify_input_capture") == .inputCapture)
        #expect(Policy.mode(for: "input_capture_staged") == .inputCaptureStaged)
        #expect(Policy.mode(for: "strict_capture") == .strictCapture)
    }

    @Test("verifier policy flags track the active mode")
    func verifierPolicyFlags() {
        typealias Policy = NativeMTPVerifierStatePolicy
        // input_capture: stash verify inputs, no per-prefix recording,
        // no staging, no per-step GDN rounding.
        #expect(Policy.mode(for: "input_capture") == .inputCapture)
        // strict_capture is the only mode that rounds GDN state per step.
        #expect(Policy.mode(for: "strict_capture") == .strictCapture)
        #expect(Policy.mode(for: "input_capture_staged") == .inputCaptureStaged)
    }

    @Test("draft strategy metadata drives routing")
    func draftStrategyMetadata() {
        // Inference-level enum (LLMServerModels.Inference's GenerationTypes).
        let dflash2 = Inference.DraftStrategy.dflash2(drafterPath: "/tmp/drafter", blockSize: 4)
        #expect(dflash2.usesBlockDiffusion)
        #expect(!dflash2.usesMTP)
        #expect(dflash2.kindName == "dflash2")
        #expect(dflash2.blockSize == 4)

        let ddtree = Inference.DraftStrategy.ddtree(branchingBudget: 8, blockSize: 16)
        #expect(ddtree.usesBlockDiffusion)
        #expect(ddtree.blockSize == 16)

        let mtp = Inference.DraftStrategy.mtp(blockSize: 4)
        #expect(mtp.usesMTP)
        #expect(!mtp.usesBlockDiffusion)

        #expect(Inference.DraftStrategy.autoregressive(numDraftTokens: 4).blockSize == nil)
    }
}
