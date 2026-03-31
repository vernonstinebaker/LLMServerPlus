import AppKit
import Combine
import Foundation
import LLMServerCLI
import LLMServerModels
import LLMServerUI

@MainActor
final class MenuBarController: NSObject, ObservableObject, MenuBarActionPerforming, NSApplicationDelegate {
    let viewModel: MenuBarViewModel
    private let runtime = ManagedRuntimeController()
    private let windowManager = WindowManager()
    private var refreshTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var quitWithoutDialog = false

    override init() {
        let vm = MenuBarViewModel(
            quitAction: {
                NSApplication.shared.terminate(nil)
            },
            diagnosticsProvider: { config in
                await MenuBarViewModel.loadRuntimeDiagnostics(config: config)
            },
            configMutator: { (config: ServerConfig) in
                let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
                guard let url = URL(string: "http://\(host):\(config.port)/settings") else {
                    throw URLError(.badURL)
                }
                var request = URLRequest(url: url, timeoutInterval: 3)
                request.httpMethod = "PUT"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONCoding.encode(SettingsDTO(from: config))
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                if let dto = try? JSONCoding.decode(SettingsDTO.self, from: data) {
                    return dto.apply(to: config)
                }
                return config
            }
        )
        self.viewModel = vm
        super.init()

        vm.stopServerAction = { [weak self] in self?.stopServerFromUI() }
        vm.reloadAction = { [weak self] in self?.reloadServerFromUI() }

        vm.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        refreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.viewModel.refreshDiagnostics()

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                await self.viewModel.refreshDiagnostics()
            }
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !self.viewModel.endpointReachable,
                  !self.viewModel.isBusy,
                  !self.viewModel.needsOnboarding else { return }
            self.startServerFromUI()
        }
    }

    deinit {
        startTask?.cancel()
        refreshTask?.cancel()
    }

    func startServerFromUI() {
        startTask?.cancel()
        viewModel.lastError = nil
        viewModel.setBusy(true)

        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let config = self.viewModel.config
            do {
                let executablePath = Bundle.main.bundleURL
                    .appendingPathComponent("Contents/MacOS/llmserverplus")
                    .path
                let env = ProcessInfo.processInfo.environment
                let handle = try await DetachedServerController.launchDetachedServer(
                    config: config,
                    executablePath: executablePath,
                    environment: env
                )
                try Task.checkCancellation()
                await self.runtime.install(handle)
                await self.viewModel.refreshDiagnostics()
                if self.viewModel.endpointReachable {
                    try? await self.viewModel.saveSettings()
                }
                self.startTask = nil
                self.viewModel.setBusy(false)
            } catch is CancellationError {
                self.startTask = nil
                self.viewModel.setBusy(false)
            } catch {
                self.viewModel.lastError = error.localizedDescription
                self.startTask = nil
                self.viewModel.setBusy(false)
            }
        }
    }

    func stopServerFromUI() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.viewModel.setBusy(true)
            await self.runtime.stop()
            await self.viewModel.refreshDiagnostics()
            self.viewModel.setBusy(false)
        }
    }

    func quitAndStopServerFromUI() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.viewModel.setBusy(true)
            await self.runtime.stop()
            self.quitWithoutDialog = true
            NSApplication.shared.terminate(nil)
        }
    }

    func reloadServerFromUI() {
        Task {
            let config = viewModel.config
            let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
            guard let url = URL(string: "http://\(host):\(config.port)/reload") else { return }
            var request = URLRequest(url: url, timeoutInterval: 3)
            request.httpMethod = "POST"
            _ = try? await URLSession.shared.data(for: request)
        }
    }

    func showSettings() {
        windowManager.showSettings(viewModel: viewModel)
    }

    func showOnboarding() {
        windowManager.showOnboarding(viewModel: viewModel)
    }

    nonisolated func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let controller = self
        return MainActor.assumeIsolated {
            if controller.quitWithoutDialog || !controller.viewModel.endpointReachable {
                return .terminateNow
            }

            let alert = NSAlert()
            alert.messageText = "Server is running"
            alert.informativeText = "The LLMServerPlus server is still running. What would you like to do?"
            alert.addButton(withTitle: "Keep Server Running")
            alert.addButton(withTitle: "Stop Server & Quit")
            alert.addButton(withTitle: "Cancel")

            let response = alert.runModal()
            switch response {
            case .alertFirstButtonReturn:
                NSApplication.shared.reply(toApplicationShouldTerminate: true)
                return .terminateNow
            case .alertSecondButtonReturn:
                Task { @MainActor in
                    await controller.runtime.stop()
                    NSApplication.shared.reply(toApplicationShouldTerminate: true)
                }
                return .terminateLater
            default:
                return .terminateCancel
            }
        }
    }
}

private actor ManagedRuntimeController {
    private var handle: DetachedServerHandle?

    func install(_ handle: DetachedServerHandle) {
        self.handle = handle
    }

    func stop() async {
        guard let handle else { return }
        await handle.stop()
        self.handle = nil
    }
}
