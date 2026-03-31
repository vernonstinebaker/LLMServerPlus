import AppKit
import Foundation
import SwiftUI
import LLMServerUI

@main
struct LLMServerPlusApp: App {
    @NSApplicationDelegateAdaptor(MenuBarController.self) var controller

    private static var isUITesting: Bool {
        let env = ProcessInfo.processInfo.environment
        return CommandLine.arguments.contains("--ui-testing") ||
               env["LLMSERVERPLUS_UI_TESTING"] == "1" ||
               env["XCTestBundlePath"] != nil ||
               env["XCTestConfigurationFilePath"] != nil ||
               env["XCInjectBundleInto"] != nil
    }

    private static var uiTestWindowManager: WindowManager?

    init() {
        if !Self.isUITesting {
            NSApplication.shared.setActivationPolicy(.accessory)
        } else {
            NotificationCenter.default.addObserver(
                forName: NSApplication.didFinishLaunchingNotification,
                object: nil,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    let wm = WindowManager()
                    let vm = MenuBarViewModel(
                        quitAction: { NSApplication.shared.terminate(nil) },
                        diagnosticsProvider: { _ in RuntimeDiagnostics() },
                        configMutator: { config in config }
                    )
                    wm.showSettings(viewModel: vm)
                    Self.uiTestWindowManager = wm
                }
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            StatusPanelView(viewModel: controller.viewModel, actions: controller)
        } label: {
            Image(systemName: "server.rack")
                .symbolVariant(controller.viewModel.endpointReachable ? .fill : .none)
                .foregroundStyle(controller.viewModel.endpointReachable ? .green : .secondary)
                .help("LLMServerPlus")
        }
        .menuBarExtraStyle(.window)
    }
}
