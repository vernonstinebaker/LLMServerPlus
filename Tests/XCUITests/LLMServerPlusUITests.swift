import Foundation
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
        let configRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("llmserverplus-ui-tests-\(UUID().uuidString)", isDirectory: true)
        let configDir = configRoot.appendingPathComponent("config", isDirectory: true)
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let configPath = configDir.appendingPathComponent("config.json")
        let configJSON = """
        {
          "port": 5801,
          "modelsDirectory": "/tmp/models",
          "allowedOrigins": ["*"],
          "trustLoopback": true,
          "listenHost": "127.0.0.1",
          "mcpEnabled": true,
          "mcp_servers": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "lightpanda-mcp",
              "enabled": true,
              "transport": "stdio",
              "command": "/Users/user/bin/lightpanda-mcp",
              "arguments": ["mcp"],
              "environment": {},
              "headers": {},
              "autoConnect": true,
              "toolPrefix": "lightpanda_mcp",
              "toolCallTimeoutSeconds": 45
            }
          ],
          "providers": [],
          "logLevel": "info",
          "modelIdleTimeoutSeconds": 600,
          "maxCachedModels": 2,
          "maxConcurrentInferenceSlots": 1,
          "maxInferenceQueueDepth": 10,
          "maxPrefixCachesPerModel": 2,
          "maxPrefixKeyTokens": 512,
          "kvCachePolicy": "auto"
        }
        """
        try? configJSON.data(using: .utf8)?.write(to: configPath)
        app?.launchEnvironment["LLMSERVERPLUS_UI_TEST_MCP_DETAILS"] = """
        [{
          "name":"lightpanda-mcp",
          "connected":true,
          "toolCount":2,
          "lastError":null,
          "tools":[
            {"name":"lightpanda_mcp_navigate","description":"Navigate to a page","inputSchema":{"type":"object"}},
            {"name":"lightpanda_mcp_screenshot","description":"Capture a screenshot","inputSchema":{"type":"object"}}
          ]
        }]
        """
        app?.launchEnvironment["LLMSERVERPLUS_CONFIG_DIR"] = configDir.path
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
    func testFirstMCPEditSheetOpensPopulated() {
        launchedApp.launch()
        XCTAssertTrue(launchedApp.windows.firstMatch.waitForExistence(timeout: 5))

        launchedApp.buttons["MCP"].click()
        XCTAssertTrue(
            launchedApp.staticTexts["Connected MCP servers and bridge routing"].waitForExistence(timeout: 3)
        )

        let editButton = launchedApp.buttons["mcp.server.edit.lightpanda-mcp"]
        XCTAssertTrue(editButton.waitForExistence(timeout: 3))
        editButton.click()

        let nameField = launchedApp.textFields["mcp.sheet.name"]
        let commandField = launchedApp.textFields["mcp.sheet.command"]
        let toolPrefixField = launchedApp.textFields["mcp.sheet.toolPrefix"]

        XCTAssertTrue(nameField.waitForExistence(timeout: 3))
        XCTAssertEqual(nameField.value as? String, "lightpanda-mcp")
        XCTAssertEqual(commandField.value as? String, "/Users/user/bin/lightpanda-mcp")
        XCTAssertEqual(toolPrefixField.value as? String, "lightpanda_mcp")
    }

    @MainActor
    func testMCPShowsConnectionEndpoint() {
        launchedApp.launch()
        XCTAssertTrue(launchedApp.windows.firstMatch.waitForExistence(timeout: 5))

        launchedApp.buttons["MCP"].click()

        XCTAssertTrue(launchedApp.staticTexts["mcp.connection.endpoint"].waitForExistence(timeout: 3))
        XCTAssertEqual(
            launchedApp.staticTexts["mcp.connection.endpoint"].label,
            "http://127.0.0.1:5801/mcp"
        )
        XCTAssertTrue(launchedApp.buttons["mcp.connection.copy"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testMCPDisclosureShowsTools() {
        launchedApp.launch()
        XCTAssertTrue(launchedApp.windows.firstMatch.waitForExistence(timeout: 5))

        launchedApp.buttons["MCP"].click()
        let disclosureButton = launchedApp.buttons["mcp.server.disclosure.lightpanda-mcp"]
        XCTAssertTrue(disclosureButton.waitForExistence(timeout: 3))
        disclosureButton.click()

        let navigateTool = launchedApp.staticTexts.matching(NSPredicate(
            format: "identifier == %@ OR label == %@",
            "mcp.server.tool.lightpanda-mcp.lightpanda_mcp_navigate",
            "lightpanda_mcp_navigate"
        )).firstMatch
        let screenshotTool = launchedApp.staticTexts.matching(NSPredicate(
            format: "identifier == %@ OR label == %@",
            "mcp.server.tool.lightpanda-mcp.lightpanda_mcp_screenshot",
            "lightpanda_mcp_screenshot"
        )).firstMatch

        XCTAssertTrue(navigateTool.waitForExistence(timeout: 3))
        XCTAssertTrue(screenshotTool.waitForExistence(timeout: 3))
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
