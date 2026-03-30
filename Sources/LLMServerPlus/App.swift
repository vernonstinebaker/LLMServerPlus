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
        arguments.dropFirst().contains { !$0.hasPrefix("-psn_") }
    }
}

@MainActor
private struct LLMServerPlusMenuBarApp: App {
    @StateObject private var controller = MenuBarController()

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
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
