import XCTest

final class LLMServerPlusUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments.append("--ui-testing")
        app.terminate()
    }

    override func tearDown() {
        app.terminate()
        app = nil
        super.tearDown()
    }

    // MARK: - Settings Window

    @MainActor
    func testSettingsWindowOpensOnUITestingLaunch() throws {
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(
            window.waitForExistence(timeout: 5),
            "Settings window should appear automatically when LLMSERVERPLUS_UI_TESTING=1"
        )
    }

    @MainActor
    func testSettingsWindowHasExpectedTitle() throws {
        app.launch()
        XCTAssertTrue(
            app.windows["LLMServerPlus Settings"].waitForExistence(timeout: 5),
            "Settings window should have title 'LLMServerPlus Settings'"
        )
    }

    @MainActor
    func testSettingsSidebarHasAllTabs() throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5))

        let expectedTabs = ["Server", "Providers", "MCP", "Diagnostics", "Models", "Logs"]
        for tabName in expectedTabs {
            XCTAssertTrue(
                app.buttons[tabName].waitForExistence(timeout: 3),
                "Settings sidebar should have '\(tabName)' tab"
            )
        }
    }

    @MainActor
    func testServerTabIsSelectedByDefault() throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5))

        XCTAssertTrue(
            app.staticTexts["Networking, storage, and security"].waitForExistence(timeout: 3),
            "Server tab description should be visible when Server tab is selected by default"
        )
    }

    @MainActor
    func testCanNavigateToProvidersTab() throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5))

        app.buttons["Providers"].click()

        XCTAssertTrue(
            app.staticTexts["Remote provider connections and API credentials"].waitForExistence(timeout: 3),
            "Providers tab description should appear after clicking Providers"
        )
    }

    @MainActor
    func testCanNavigateToModelsTab() throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5))

        app.buttons["Models"].click()

        XCTAssertTrue(
            app.staticTexts["Local MLX models in your models directory"].waitForExistence(timeout: 3),
            "Models tab description should appear after clicking Models"
        )
    }

    @MainActor
    func testCanNavigateToDiagnosticsTab() throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5))

        app.buttons["Diagnostics"].click()

        XCTAssertTrue(
            app.staticTexts["Live health status for providers and MCP servers"].waitForExistence(timeout: 3),
            "Diagnostics tab description should appear after clicking Diagnostics"
        )
    }

    @MainActor
    func testServerTabHasPortTextField() throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5))

        XCTAssertTrue(
            app.textFields.firstMatch.waitForExistence(timeout: 3),
            "Server tab should contain at least one text field (port)"
        )
    }

    @MainActor
    func testSidebarCanBeCollapsed() throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5))

        XCTAssertTrue(app.buttons["Server"].waitForExistence(timeout: 3))

        let collapseButton = app.buttons["sidebar.left"]
        if collapseButton.waitForExistence(timeout: 2) {
            collapseButton.click()
            XCTAssertFalse(app.buttons["Server"].exists, "Tab labels should be hidden when sidebar is collapsed")
        }
    }
}
