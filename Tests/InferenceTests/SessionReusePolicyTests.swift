import Foundation
@testable import Inference
import Testing

struct SessionReusePolicyTests {
    @Test("a tool-bearing request with a session key is reusable")
    func toolBearingRequestWithSessionIsReusable() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "agent-miner1",
            hasMedia: false,
            draftStrategy: nil,
            thinkingBudgetTokens: nil,
            laneAvailable: true
        )
        #expect(decision == .reuse(key: "agent-miner1"))
    }

    @Test("multi-slot does not disable reuse when the lane is available")
    func multiSlotDoesNotDisableReuseWhenLaneAvailable() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "agent-miner1",
            hasMedia: false,
            draftStrategy: nil,
            thinkingBudgetTokens: nil,
            laneAvailable: true
        )
        #expect(decision == .reuse(key: "agent-miner1"))
    }

    @Test("an exhausted lane falls back to stateless")
    func laneExhaustedFallsBackToStateless() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "agent-miner1",
            hasMedia: false,
            draftStrategy: nil,
            thinkingBudgetTokens: nil,
            laneAvailable: false
        )
        #expect(decision == .stateless(reason: .laneBusy))
    }

    @Test("a request without a session key stays stateless")
    func noSessionKeyIsStateless() {
        let decision = SessionReusePolicy.decide(
            sessionKey: nil,
            hasMedia: false,
            draftStrategy: nil,
            thinkingBudgetTokens: nil,
            laneAvailable: true
        )
        #expect(decision == .stateless(reason: .noKey))
    }

    @Test("a draft strategy still bypasses reuse")
    func draftStrategyStillBypassesReuse() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "agent-miner1",
            hasMedia: false,
            draftStrategy: .mtp(blockSize: 4),
            thinkingBudgetTokens: nil,
            laneAvailable: true
        )
        #expect(decision == .stateless(reason: .draftStrategy))
    }

    @Test("a thinking budget still bypasses reuse")
    func thinkingBudgetStillBypassesReuse() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "agent-miner1",
            hasMedia: false,
            draftStrategy: nil,
            thinkingBudgetTokens: 512,
            laneAvailable: true
        )
        #expect(decision == .stateless(reason: .thinkingBudget))
    }

    @Test("media still bypasses reuse")
    func mediaStillBypassesReuse() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "agent-miner1",
            hasMedia: true,
            draftStrategy: nil,
            thinkingBudgetTokens: nil,
            laneAvailable: true
        )
        #expect(decision == .stateless(reason: .media))
    }

    @Test("regression: plain-text single-slot explicit key still reuses")
    func regressionCurrentPlainTextSingleSlot() {
        let decision = SessionReusePolicy.decide(
            sessionKey: "bench-session",
            hasMedia: false,
            draftStrategy: nil,
            thinkingBudgetTokens: nil,
            laneAvailable: true
        )
        #expect(decision == .reuse(key: "bench-session"))
    }

    @Test("regression: no key with implicit policies off stays stateless")
    func regressionNoKeyWithImplicitOff() {
        let decision = SessionReusePolicy.decide(
            sessionKey: nil,
            hasMedia: false,
            draftStrategy: nil,
            thinkingBudgetTokens: nil,
            laneAvailable: true
        )
        #expect(decision == .stateless(reason: .noKey))
    }
}
