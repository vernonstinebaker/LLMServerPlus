import AppKit
import Foundation
import LLMServerModels
import LLMServerUI
import SwiftUI

@main
struct LLMServerPlusApp: App {
    @NSApplicationDelegateAdaptor(MenuBarController.self)
    var controller

    private static var isUITesting: Bool {
        let env = ProcessInfo.processInfo.environment
        return CommandLine.arguments.contains("--ui-testing") ||
            env["LLMSERVERPLUS_UI_TESTING"] == "1" ||
            env["XCTestBundlePath"] != nil ||
            env["XCTestConfigurationFilePath"] != nil ||
            env["XCInjectBundleInto"] != nil
    }

    init() {
        let env = ProcessInfo.processInfo.environment
        if !Self.isUITesting {
            NSApplication.shared.setActivationPolicy(.accessory)
        } else {
            NotificationCenter.default.addObserver(
                forName: NSApplication.didFinishLaunchingNotification,
                object: nil,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    let mcpDetails: [MCPServerDiagnostic] = if
                        let raw = env["LLMSERVERPLUS_UI_TEST_MCP_DETAILS"]?.data(using: .utf8)
                    {
                        ((try? JSONCoding.decode([UITestMCPDiagnostic].self, from: raw)) ?? []).map {
                            $0.runtimeValue()
                        }
                    } else {
                        []
                    }
                    let wm = WindowManager(activatesApp: !Self.isUITesting)
                    let vm = MenuBarViewModel(
                        quitAction: { NSApplication.shared.terminate(nil) },
                        diagnosticsProvider: { _ in RuntimeDiagnostics(mcpDetails: mcpDetails) },
                        configMutator: { config in config },
                        mcpDiagnosticsFetcher: { _, _ in mcpDetails }
                    )
                    wm.showSettings(viewModel: vm)
                }
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            StatusPanelView(viewModel: controller.viewModel, actions: controller)
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "server.rack")
                Circle()
                    .fill(controller.viewModel.endpointReachable ? Color.green : Color.red)
                    .frame(width: 5, height: 5)
                    .offset(x: 2, y: 2)
            }
            .help("LLMServerPlus")
        }
        .menuBarExtraStyle(.window)
    }
}

private struct UITestMCPDiagnostic: Codable {
    let name: String
    let connected: Bool
    let toolCount: Int
    let tools: [MCPToolDescriptor]

    func runtimeValue() -> MCPServerDiagnostic {
        MCPServerDiagnostic(
            name: name,
            connected: connected,
            toolCount: toolCount,
            tools: tools
        )
    }
}
