import AppKit
import SwiftUI

@MainActor
public final class WindowManager {
    private let activatesApp: Bool

    public init(activatesApp: Bool = true) {
        self.activatesApp = activatesApp
    }

    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    public func showSettings(viewModel: MenuBarViewModel) {
        if let window = settingsWindow {
            present(window)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(viewModel: viewModel))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "LLMServerPlus Settings"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = .windowBackgroundColor
        window.contentViewController = hosting
        window.center()
        window.isReleasedWhenClosed = false
        present(window)

        settingsWindow = window
    }

    public func showOnboarding(viewModel: MenuBarViewModel) {
        if let window = onboardingWindow {
            present(window)
            return
        }

        let hosting = NSHostingController(rootView: OnboardingView(viewModel: viewModel))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "LLMServerPlus Setup"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = .windowBackgroundColor
        window.contentViewController = hosting
        window.center()
        window.isReleasedWhenClosed = false
        present(window)

        onboardingWindow = window
    }

    private func present(_ window: NSWindow) {
        window.makeKeyAndOrderFront(nil)
        if activatesApp {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
