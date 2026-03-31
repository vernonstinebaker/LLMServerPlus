import AppKit
import Foundation
import SwiftUI
import LLMServerCLI
import LLMServerModels
import LLMServerUI
import Inference
import Providers
import ServerCore

@main
enum Entry {
    static func main() async {
        if isCLIInvocation(arguments: CommandLine.arguments) {
            await CLICommandRunner.run()
            return
        }
        await MainActor.run {
            LLMServerPlusMenuBarApp.main()
        }
    }

    private static func isCLIInvocation(arguments: [String]) -> Bool {
        let cliVerbs: Set<String> = [
            "serve", "list", "stress", "providers", "provider",
            "mcp", "status", "stop", "reload", "help", "--help", "-h"
        ]
        return arguments.count > 1 && cliVerbs.contains(arguments[1])
    }
}

@MainActor
private struct LLMServerPlusMenuBarApp: App {
    @StateObject private var controller = MenuBarController()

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
        if !LLMServerPlusMenuBarApp.isUITesting {
            NSApplication.shared.setActivationPolicy(.accessory)
        } else {
            NotificationCenter.default.addObserver(
                forName: NSApplication.didFinishLaunchingNotification,
                object: nil,
                queue: .main
            ) { _ in
                let wm = WindowManager()
                let vm = MenuBarViewModel(
                    quitAction: { NSApplication.shared.terminate(nil) },
                    diagnosticsProvider: { _ in RuntimeDiagnostics() },
                    configMutator: { config in config }
                )
                wm.showSettings(viewModel: vm)
                LLMServerPlusMenuBarApp.uiTestWindowManager = wm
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
