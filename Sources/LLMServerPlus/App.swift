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
            MenuBarRootView(viewModel: controller.viewModel, actions: controller)
        } label: {
            MenuBarExtraLabelView(viewModel: controller.viewModel)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarExtraLabelView: View {
    @ObservedObject var viewModel: MenuBarViewModel

    var body: some View {
        Image(systemName: viewModel.isServerAvailable ? "bolt.circle.fill" : "bolt.circle")
            .help("LLMServerPlus")
    }
}
