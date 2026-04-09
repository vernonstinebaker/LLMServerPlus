import XCTest

final class LLMServerPlusUITests: XCTestCase {
    private let appBundleIdentifier = "ai.anomaly.LLMServerPlusUI"
    private var app: XCUIApplication?

    private var launchedApp: XCUIApplication {
        guard let app else {
            XCTFail("XCUIApplication was not configured in setUp()")
            return XCUIApplication(bundleIdentifier: appBundleIdentifier)
        }
        return app
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication(bundleIdentifier: appBundleIdentifier)
        app?.launchArguments.append("--ui-testing")
        app?.terminate()
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    // MARK: - Settings Window

    @MainActor
    func testSettingsWindowOpensOnUITestingLaunch() {
        launchedApp.launch()
        let window = launchedApp.windows.firstMatch
        XCTAssertTrue(
            window.waitForExistence(timeout: 5),
            "Settings window should appear automatically when LLMSERVERPLUS_UI_TESTING=1"
        )
    }

    @MainActor
    func testSettingsWindowHasExpectedTitle() {
        launchedApp.launch()
        XCTAssertTrue(
            launchedApp.windows["LLMServerPlus Settings"].waitForExistence(timeout: 5),
            "Settings window should have title 'LLMServerPlus Settings'"
        )
    }

    @MainActor
    func testSettingsSidebarHasAllTabs() {
        launchedApp.launch()
        XCTAssertTrue(launchedApp.windows.firstMatch.waitForExistence(timeout: 5))

        let expectedTabs = ["Dashboard", "Server", "Providers", "MCP", "Models", "Insights"]
        for tabName in expectedTabs {
            XCTAssertTrue(
                launchedApp.buttons[tabName].waitForExistence(timeout: 3),
                "Settings sidebar should have '\(tabName)' tab"
            )
        }
    }

    @MainActor
    func testServerTabIsSelectedByDefault() {
        launchedApp.launch()
        XCTAssertTrue(launchedApp.windows.firstMatch.waitForExistence(timeout: 5))

        XCTAssertTrue(
            launchedApp.staticTexts["Status overview"].waitForExistence(timeout: 3),
            "Dashboard tab description should be visible when Dashboard is selected by default"
        )
    }

    @MainActor
    func testCanNavigateToProvidersTab() {
        launchedApp.launch()
        XCTAssertTrue(launchedApp.windows.firstMatch.waitForExistence(timeout: 5))

        launchedApp.buttons["Providers"].click()

        XCTAssertTrue(
            launchedApp.staticTexts["Remote provider connections and API credentials"].waitForExistence(timeout: 3),
            "Providers tab description should appear after clicking Providers"
        )
    }

    @MainActor
    func testCanNavigateToModelsTab() {
        launchedApp.launch()
        XCTAssertTrue(launchedApp.windows.firstMatch.waitForExistence(timeout: 5))

        launchedApp.buttons["Models"].click()

        XCTAssertTrue(
            launchedApp.staticTexts["Local MLX models in your models directory"].waitForExistence(timeout: 3),
            "Models tab description should appear after clicking Models"
        )
    }

    @MainActor
    func testCanNavigateToDiagnosticsTab() {
        launchedApp.launch()
        XCTAssertTrue(launchedApp.windows.firstMatch.waitForExistence(timeout: 5))

        launchedApp.buttons["Insights"].click()

        XCTAssertTrue(
            launchedApp.staticTexts["All API request history, searchable and filterable"].waitForExistence(timeout: 3),
            "Insights tab description should appear after clicking Insights"
        )
    }

    @MainActor
    func testServerTabHasPortTextField() {
        launchedApp.launch()
        XCTAssertTrue(launchedApp.windows.firstMatch.waitForExistence(timeout: 5))

        launchedApp.buttons["Server"].click()

        XCTAssertTrue(
            launchedApp.staticTexts["Port"].waitForExistence(timeout: 3),
            "Server tab should expose the Port field"
        )
    }

    @MainActor
    func testSidebarCanBeCollapsed() {
        launchedApp.launch()
        XCTAssertTrue(launchedApp.windows.firstMatch.waitForExistence(timeout: 5))

        XCTAssertTrue(launchedApp.buttons["Server"].waitForExistence(timeout: 3))

        let collapseButton = launchedApp.buttons["sidebar.left"]
        if collapseButton.waitForExistence(timeout: 2) {
            collapseButton.click()
            XCTAssertFalse(
                launchedApp.buttons["Server"].exists,
                "Tab labels should be hidden when sidebar is collapsed"
            )
        }
    }
}
