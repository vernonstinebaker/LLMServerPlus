import AppKit
import Dispatch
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
    static func main() {
        if isCLIInvocation(arguments: CommandLine.arguments) {
            runCLIFromMain()
            return
        }
        LLMServerPlusMenuBarApp.main()
    }

    private static func isCLIInvocation(arguments: [String]) -> Bool {
        arguments.dropFirst().contains { !$0.hasPrefix("-psn_") }
    }

    private static func runCLIFromMain() {
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            await CLICommandRunner.run()
            semaphore.signal()
        }
        semaphore.wait()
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
