import Foundation
import LLMServerModels
import LLMServerUI
import Testing

@MainActor
struct MenuBarViewModelPollingTests {
    @Test("insights polling requests a bounded log page")
    func insightsTickRequestsBoundedPage() async {
        let urls = LockedURLs()
        let viewModel = makePollingViewModel(logPageLoader: { url, _ in
            await urls.append(url)
            return RequestLogResponse(entries: [])
        })

        viewModel.setInsightsPolling(true, interval: .milliseconds(40))
        #expect(viewModel.isInsightsPolling)
        try? await Task.sleep(for: .milliseconds(120))
        viewModel.setInsightsPolling(false)
        #expect(!viewModel.isInsightsPolling)

        let fetched = await urls.values()
        #expect(fetched.count >= 2)
        #expect(fetched.allSatisfy { $0.absoluteString.contains("limit=\(RequestLogResponse.defaultPageSize)") })
        #expect(fetched.contains { $0.path == "/log" })
        #expect(!fetched.contains { $0.absoluteString.contains("limit=5000") })
    }

    @Test("insights polling does not run while Insights is hidden")
    func noLogPollingWhileInsightsHidden() async {
        let urls = LockedURLs()
        let viewModel = makePollingViewModel(logPageLoader: { url, _ in
            await urls.append(url)
            return RequestLogResponse(entries: [])
        })

        viewModel.setSettingsPolling(true, interval: .milliseconds(40))
        viewModel.setHealthPolling(true, interval: .milliseconds(40))
        try? await Task.sleep(for: .milliseconds(90))
        #expect(await urls.values().isEmpty)

        viewModel.configureDiagnostics(for: .insights)
        try? await Task.sleep(for: .milliseconds(90))
        #expect(await urls.values().isEmpty == false)

        viewModel.configureDiagnostics(for: .server)
        let countAfterHide = await urls.values().count
        try? await Task.sleep(for: .milliseconds(90))
        #expect(await urls.values().count == countAfterHide)
        #expect(!viewModel.isInsightsPolling)
    }

    @Test("enabling insights polling twice does not start a duplicate loop")
    func insightsPollingIsNotDuplicated() async {
        let urls = LockedURLs()
        let viewModel = makePollingViewModel(logPageLoader: { url, _ in
            await urls.append(url)
            return RequestLogResponse(entries: [])
        })

        viewModel.setInsightsPolling(true, interval: .milliseconds(50))
        viewModel.setInsightsPolling(true, interval: .milliseconds(50))
        try? await Task.sleep(for: .milliseconds(70))
        viewModel.setInsightsPolling(false)

        let count = await urls.values().count
        #expect(count <= 6)
        #expect(count >= 2)
    }

    @Test("health polling cancels and does not restart after stop")
    func healthPollingCancels() async {
        let ticks = LockedCounter()
        let viewModel = makePollingViewModel(healthProbe: { _ in
            await ticks.increment()
            return true
        })

        viewModel.setHealthPolling(true, interval: .milliseconds(40))
        #expect(viewModel.isHealthPolling)
        try? await Task.sleep(for: .milliseconds(90))
        viewModel.setHealthPolling(false)
        #expect(!viewModel.isHealthPolling)
        let count = await ticks.value()
        try? await Task.sleep(for: .milliseconds(90))
        #expect(await ticks.value() == count)
        #expect(count >= 1)
    }
}

@MainActor
private func makePollingViewModel(
    logPageLoader: (@Sendable (URL, ServerConfig) async throws -> RequestLogResponse)? = nil,
    healthProbe: (@Sendable (ServerConfig) async -> Bool)? = nil
) -> MenuBarViewModel {
    let store = InMemoryAppStateStore(
        config: ServerConfig(port: 18081, listenHost: "127.0.0.1"),
        launchState: .init(hasCompletedOnboarding: true)
    )
    return MenuBarViewModel(
        store: store,
        quitAction: {},
        diagnosticsProvider: { _ in RuntimeDiagnostics(endpointReachable: true) },
        healthProbe: healthProbe,
        logPageLoader: logPageLoader
    )
}

private actor LockedURLs {
    private var stored: [URL] = []

    func append(_ url: URL) {
        stored.append(url)
    }

    func values() -> [URL] {
        stored
    }
}

private actor LockedCounter {
    private var stored = 0

    func increment() {
        stored += 1
    }

    func value() -> Int {
        stored
    }
}
