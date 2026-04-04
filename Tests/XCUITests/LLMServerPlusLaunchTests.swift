import XCTest

final class LLMServerPlusLaunchTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testAppLaunchesWithoutCrashing() {
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }

        let isRunning = app.state == .runningBackground || app.state == .runningForeground
        XCTAssertTrue(isRunning, "App should be running after launch")
    }

    @MainActor
    func testAppLaunchPerformance() {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
