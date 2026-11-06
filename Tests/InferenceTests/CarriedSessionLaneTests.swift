import Foundation
@testable import Inference
import Testing

struct CarriedSessionLaneTests {
    @Test("the lane grants up to the configured count (default 1)")
    func laneGrantsUpToConfiguredCount() async {
        let lane = CarriedSessionLane(maxActive: 1)
        let granted = await lane.acquire(key: "agent-miner1")
        #expect(granted)
    }

    @Test("a second concurrent key is denied; after release a third key is granted")
    func secondConcurrentKeyIsDenied() async {
        let lane = CarriedSessionLane(maxActive: 1)
        _ = await lane.acquire(key: "agent-miner1")
        let denied = await lane.acquire(key: "agent-miner2")
        #expect(!denied)
        await lane.release(key: "agent-miner1")
        let granted = await lane.acquire(key: "agent-miner3")
        #expect(granted)
    }

    @Test("the same key can reacquire after release")
    func sameKeyReacquireAfterReleaseSucceeds() async {
        let lane = CarriedSessionLane(maxActive: 1)
        _ = await lane.acquire(key: "agent-miner1")
        await lane.release(key: "agent-miner1")
        let granted = await lane.acquire(key: "agent-miner1")
        #expect(granted)
    }

    @Test("a denied acquire does not consume a slot")
    func deniedAcquireDoesNotConsumeASlot() async {
        let lane = CarriedSessionLane(maxActive: 1)
        _ = await lane.acquire(key: "agent-miner1")
        _ = await lane.acquire(key: "agent-miner2")
        await lane.release(key: "agent-miner1")
        let granted = await lane.acquire(key: "agent-miner3")
        #expect(granted)
    }

    @Test("the same key held twice counts once and one release frees the slot")
    func sameKeyHeldCountsOnce() async {
        let lane = CarriedSessionLane(maxActive: 1)
        _ = await lane.acquire(key: "agent-miner1")
        let reentrant = await lane.acquire(key: "agent-miner1")
        #expect(reentrant)
        await lane.release(key: "agent-miner1")
        let other = await lane.acquire(key: "agent-miner2")
        #expect(other)
    }
}
