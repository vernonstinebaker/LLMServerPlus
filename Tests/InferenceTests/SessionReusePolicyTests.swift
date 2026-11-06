import Foundation
@testable import Inference
import Testing

struct SessionReusePolicyTests {
    @Test("a tool-bearing request with a session key is reusable")
    func toolBearingRequestWithSessionIsReusable() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "agent-miner1",
            hasTools: true,
            hasMedia: false,
            draftStrategy: nil,
            mtpBlockSize: nil,
            thinkingBudgetTokens: nil,
            slots: 3,
            laneAvailable: true
        )
        #expect(decision == .reuse(key: "agent-miner1"))
    }

    @Test("multi-slot does not disable reuse when the lane is available")
    func multiSlotDoesNotDisableReuseWhenLaneAvailable() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "agent-miner1",
            hasTools: false,
            hasMedia: false,
            draftStrategy: nil,
            mtpBlockSize: nil,
            thinkingBudgetTokens: nil,
            slots: 3,
            laneAvailable: true
        )
        #expect(decision == .reuse(key: "agent-miner1"))
    }

    @Test("an exhausted lane falls back to stateless")
    func laneExhaustedFallsBackToStateless() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "agent-miner1",
            hasTools: false,
            hasMedia: false,
            draftStrategy: nil,
            mtpBlockSize: nil,
            thinkingBudgetTokens: nil,
            slots: 3,
            laneAvailable: false
        )
        #expect(decision == .stateless(reason: .laneBusy))
    }

    @Test("a request without a session key stays stateless")
    func noSessionKeyIsStateless() {
        let decision = SessionReusePolicy.decide(
            sessionKey: nil,
            hasTools: true,
            hasMedia: false,
            draftStrategy: nil,
            mtpBlockSize: nil,
            thinkingBudgetTokens: nil,
            slots: 3,
            laneAvailable: true
        )
        #expect(decision == .stateless(reason: .noKey))
    }

    @Test("a draft strategy still bypasses reuse")
    func draftStrategyStillBypassesReuse() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "agent-miner1",
            hasTools: false,
            hasMedia: false,
            draftStrategy: .mtp(blockSize: 4),
            mtpBlockSize: 4,
            thinkingBudgetTokens: nil,
            slots: 1,
            laneAvailable: true
        )
        #expect(decision == .stateless(reason: .draftStrategy))
    }

    @Test("a thinking budget still bypasses reuse")
    func thinkingBudgetStillBypassesReuse() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "agent-miner1",
            hasTools: false,
            hasMedia: false,
            draftStrategy: nil,
            mtpBlockSize: nil,
            thinkingBudgetTokens: 512,
            slots: 1,
            laneAvailable: true
        )
        #expect(decision == .stateless(reason: .thinkingBudget))
    }

    @Test("media still bypasses reuse")
    func mediaStillBypassesReuse() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "agent-miner1",
            hasTools: false,
            hasMedia: true,
            draftStrategy: nil,
            mtpBlockSize: nil,
            thinkingBudgetTokens: nil,
            slots: 1,
            laneAvailable: true
        )
        #expect(decision == .stateless(reason: .media))
    }

    @Test("regression: plain-text single-slot explicit key still reuses")
    func regressionCurrentPlainTextSingleSlot() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "bench-session",
            hasTools: false,
            hasMedia: false,
            draftStrategy: nil,
            mtpBlockSize: nil,
            thinkingBudgetTokens: nil,
            slots: 1,
            laneAvailable: true
        )
        #expect(decision == .reuse(key: "bench-session"))
    }

    @Test("regression: no key with implicit policies off stays stateless")
    func regressionNoKeyWithImplicitOff() {
        let decision = SessionReusePolicy.decide(
            sessionKey: nil,
            hasTools: false,
            hasMedia: false,
            draftStrategy: nil,
            mtpBlockSize: nil,
            thinkingBudgetTokens: nil,
            slots: 1,
            laneAvailable: true
        )
        #expect(decision == .stateless(reason: .noKey))
    }
}
