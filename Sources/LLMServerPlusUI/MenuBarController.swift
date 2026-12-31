import AppKit
import Combine
import Foundation
import LLMServerCLI
import LLMServerModels
import LLMServerUI

@MainActor
final class MenuBarController: NSObject, ObservableObject, MenuBarActionPerforming, NSApplicationDelegate {
    let viewModel: MenuBarViewModel
    let runtime = ManagedRuntimeController()
    private let windowManager = WindowManager()
    var startTask: Task<Void, Never>?
    var unexpectedRestartAttempts = 0
    private var cancellables = Set<AnyCancellable>()
    var quitWithoutDialog = false

    override init() {
        let stopBox = ActionBox()
        let quitMenuBarBox = ActionBox()
        let quitAllBox = ActionBox()
        let configProviderBox = ConfigProviderBox()
        let vm = MenuBarViewModel(
            quitAction: { NSApplication.shared.terminate(nil) },
            stopServerAction: { stopBox.action?() },
            quitMenuBarAction: { quitMenuBarBox.action?() },
            quitAllAction: { quitAllBox.action?() },
            diagnosticsProvider: { config in
                await ServerAPIClient.loadRuntimeDiagnostics(config: config, includeModels: false)
            },
            configMutator: { updated in
                let target = await configProviderBox.current() ?? updated
                return try await ServerAPIClient.mutateRemoteConfig(updated, target: target)
            },
            launchAtLoginToggle: Self.toggleLaunchAtLogin
        )
        viewModel = vm
        super.init()
        configProviderBox.provider = { [weak vm] in vm?.config }

        stopBox.action = { [weak self] in self?.stopServerFromUI() }
        quitMenuBarBox.action = { [weak self] in
            guard let self else { return }
            quitWithoutDialog = true
            NSApplication.shared.terminate(nil)
        }
        quitAllBox.action = { [weak self] in self?.quitAndStopServerFromUI() }

        vm.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)

        viewModel.setHealthPolling(true)
        Task { @MainActor [weak self] in
            await self?.autoStartServerIfNeeded()
        }
    }

    func showSettings() {
        windowManager.showSettings(viewModel: viewModel)
    }

    func showOnboarding() {
        windowManager.showOnboarding(viewModel: viewModel)
    }

    private func autoStartServerIfNeeded() async {
        try? await Task.sleep(for: ServerAutoStart.initialDelay)
        for attempt in 1 ... ServerAutoStart.maxAttempts {
            guard
                ServerAutoStart.shouldAttempt(
                    endpointReachable: viewModel.endpointReachable,
                    isBusy: viewModel.isBusy,
                    needsOnboarding: viewModel.needsOnboarding
                ) else { return }
            startServerFromUI()
            if let task = startTask {
                await task.value
            }
            if viewModel.endpointReachable { return }
            if attempt < ServerAutoStart.maxAttempts {
                try? await Task.sleep(for: ServerAutoStart.retryDelay)
            }
        }
    }

    deinit {
        startTask?.cancel()
    }
}

private final class ActionBox {
    var action: (() -> Void)?
}

@MainActor
private final class ConfigProviderBox {
    var provider: (() -> ServerConfig?)?

    func current() -> ServerConfig? {
        provider?()
    }
}

enum LoginItemError: LocalizedError {
    case registrationFailed(String)

    var errorDescription: String? {
        switch self {
        case let .registrationFailed(detail):
            "Failed to enable launch at login: \(detail)"
        }
    }
}
