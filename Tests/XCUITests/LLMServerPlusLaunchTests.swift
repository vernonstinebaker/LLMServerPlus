import XCTest

final class LLMServerPlusLaunchTests: XCTestCase {
    private let appBundleIdentifier = "ai.anomaly.LLMServerPlusUI"
    private var launchPerformanceEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_UI_LAUNCH_PERF_TESTS"] == "1"
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testAppLaunchesWithoutCrashing() {
        let app = XCUIApplication(bundleIdentifier: appBundleIdentifier)
        app.launchArguments.append("--ui-testing")
        app.launch()
        defer { app.terminate() }

        let isRunning = app.state == .runningBackground || app.state == .runningForeground
        XCTAssertTrue(isRunning, "App should be running after launch")
    }

    @MainActor
    func testAppLaunchPerformance() throws {
        try XCTSkipUnless(
            launchPerformanceEnabled,
            "Set LLMSERVERPLUS_ENABLE_UI_LAUNCH_PERF_TESTS=1 to run UI launch performance metrics"
        )
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            let app = XCUIApplication(bundleIdentifier: appBundleIdentifier)
            app.launchArguments.append("--ui-testing")
            app.terminate()
            app.launch()
            app.terminate()
        }
    }
}
