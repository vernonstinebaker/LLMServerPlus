import Testing
@testable import ServerCore

@Suite("RateLimiter Tests")
struct RateLimiterTests {
    @Test("allows requests within limit")
    func allowsRequestsWithinLimit() async {
        let limiter = RateLimiter(maxRequests: 3, windowSeconds: 60)
        #expect(await limiter.allow() == true)
        #expect(await limiter.allow() == true)
        #expect(await limiter.allow() == true)
    }

    @Test("rejects request exceeding limit")
    func rejectsRequestExceedingLimit() async {
        let limiter = RateLimiter(maxRequests: 2, windowSeconds: 60)
        _ = await limiter.allow()
        _ = await limiter.allow()
        #expect(await limiter.allow() == false)
    }

    @Test("expired timestamps slide out of window")
    func expiredTimestampsSlideOut() async {
        let limiter = RateLimiter(maxRequests: 2, windowSeconds: 0.05)
        _ = await limiter.allow()
        _ = await limiter.allow()
        #expect(await limiter.allow() == false)
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(await limiter.allow() == true)
    }

    @Test("unlimited limiter always allows")
    func unlimitedAlwaysAllows() async {
        let limiter = RateLimiter(maxRequests: 0, windowSeconds: 1)
        for _ in 0..<100 {
            #expect(await limiter.allow() == true)
        }
    }
}
