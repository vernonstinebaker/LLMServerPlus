import LLMServerCLI
import Testing

struct ServerAutoStartTests {
    @Test("auto-start runs only when the endpoint is down, idle, and onboarded")
    func shouldAttemptGates() {
        #expect(
            ServerAutoStart.shouldAttempt(
                endpointReachable: false,
                isBusy: false,
                needsOnboarding: false
            )
        )
        #expect(
            !ServerAutoStart.shouldAttempt(
                endpointReachable: true,
                isBusy: false,
                needsOnboarding: false
            )
        )
        #expect(
            !ServerAutoStart.shouldAttempt(
                endpointReachable: false,
                isBusy: true,
                needsOnboarding: false
            )
        )
        #expect(
            !ServerAutoStart.shouldAttempt(
                endpointReachable: false,
                isBusy: false,
                needsOnboarding: true
            )
        )
    }
}
