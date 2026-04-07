import XCTest

final class LLMServerPlusLaunchTests: XCTestCase {
    private let appBundleIdentifier = "ai.anomaly.LLMServerPlusUI"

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
    func testAppLaunchPerformance() {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            let app = XCUIApplication(bundleIdentifier: appBundleIdentifier)
            app.launchArguments.append("--ui-testing")
            app.terminate()
            app.launch()
            app.terminate()
        }
    }
}
