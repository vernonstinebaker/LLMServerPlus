import Foundation
@testable import Inference
import Testing

struct SessionKeyResolverTests {
    private let implicitOff = SessionKeyResolver.Policy(implicitFromUser: false, implicitFromPrefix: false)
    private let implicitOn = SessionKeyResolver.Policy(implicitFromUser: true, implicitFromPrefix: true)

    @Test("an explicit session id wins over user and prefix hash")
    func explicitIdWins() {
        let key = SessionKeyResolver.resolve(
            explicit: "agent-miner1",
            user: "u",
            cacheHint: "abc",
            policy: implicitOn
        )
        #expect(key == "agent-miner1")
    }

    @Test("user falls back when implicit-from-user is on")
    func userFallback() {
        let key = SessionKeyResolver.resolve(
            explicit: nil,
            user: "miner1",
            cacheHint: nil,
            policy: SessionKeyResolver.Policy(implicitFromUser: true, implicitFromPrefix: false)
        )
        #expect(key == "user:miner1")
    }

    @Test("the prefix hash falls back when implicit-from-prefix is on")
    func prefixFallback() {
        let key = SessionKeyResolver.resolve(
            explicit: nil,
            user: nil,
            cacheHint: "deadbeef",
            policy: SessionKeyResolver.Policy(implicitFromUser: false, implicitFromPrefix: true)
        )
        #expect(key == "prefix:deadbeef")
    }

    @Test("all implicit sources disabled returns nil")
    func allImplicitDisabledReturnsNil() {
        let key = SessionKeyResolver.resolve(
            explicit: nil,
            user: "miner1",
            cacheHint: "deadbeef",
            policy: implicitOff
        )
        #expect(key == nil)
    }

    @Test("empty strings are treated as absent")
    func emptyStringsAreTreatedAsAbsent() {
        #expect(
            SessionKeyResolver.resolve(explicit: "", user: "", cacheHint: "", policy: implicitOn) == nil
        )
    }

    @Test("two agents with the same prefix hash do not collide when user is present")
    func twoDifferentAgentsWithSamePrefixHashDoNotCollideWhenUserIsPresent() {
        let miner1 = SessionKeyResolver.resolve(
            explicit: nil, user: "miner1", cacheHint: "deadbeef", policy: implicitOn
        )
        let miner2 = SessionKeyResolver.resolve(
            explicit: nil, user: "miner2", cacheHint: "deadbeef", policy: implicitOn
        )
        #expect(miner1 == "user:miner1")
        #expect(miner2 == "user:miner2")
        #expect(miner1 != miner2)
    }
}
