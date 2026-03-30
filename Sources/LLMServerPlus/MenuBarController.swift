import AppKit
import Combine
import Foundation
import LLMServerCLI
import LLMServerModels
import LLMServerUI
import Inference
import ServerCore

@MainActor
final class MenuBarController: ObservableObject, MenuBarActionPerforming {
    let viewModel: MenuBarViewModel
    private let runtime = ManagedRuntimeController()
    private let windowManager = WindowManager()
    private var refreshTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init() {
        let vm = MenuBarViewModel(
            processStatus: { pid in
                ServerProcessState.isProcessRunning(pid)
            },
            quitAction: {
                NSApplication.shared.terminate(nil)
            },
            diagnosticsProvider: { config in
                await MenuBarViewModel.loadRuntimeDiagnostics(config: config)
            },
            configMutator: { (config: ServerConfig) in
                let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
                guard let url = URL(string: "http://\(host):\(config.port)/v1/settings") else {
                    throw URLError(.badURL)
                }
                var request = URLRequest(url: url, timeoutInterval: 3)
                request.httpMethod = "PUT"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONCoding.encode(SettingsDTO(from: config))
                let (data, _) = try await URLSession.shared.data(for: request)
                let dto = try JSONCoding.decode(SettingsDTO.self, from: data)
                return dto.apply(to: config)
            }
        )
        self.viewModel = vm

        vm.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        refreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.viewModel.refreshStatus()
            await self.viewModel.refreshDiagnostics()

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                self.viewModel.refreshStatus()
                await self.viewModel.refreshDiagnostics()
            }
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !DetachedServerController.isRunning(),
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

        if CLICommandRunner.isDetachedServerRunning() {
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.viewModel.refreshStatus()
                await self.viewModel.refreshDiagnostics()
                self.viewModel.setBusy(false)
            }
            return
        }

        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.viewModel.saveSettings()
            } catch {
                self.viewModel.lastError = error.localizedDescription
                self.viewModel.setBusy(false)
                return
            }
            let config = self.viewModel.config
            do {
                let handle = try await CLICommandRunner.startServer(config: config)
                try Task.checkCancellation()
                await self.runtime.install(handle)
                self.viewModel.refreshStatus()
                await self.viewModel.refreshDiagnostics()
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
            if self.viewModel.isRunning {
                await self.runtime.stop()
            } else {
                await DetachedServerController.stopRunningServer()
            }
            self.viewModel.refreshStatus()
            await self.viewModel.refreshDiagnostics()
            self.viewModel.setBusy(false)
        }
    }

    func quitAndStopServerFromUI() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.viewModel.setBusy(true)
            if self.viewModel.isRunning {
                await self.runtime.stop()
            } else {
                await DetachedServerController.stopRunningServer()
            }
            NSApplication.shared.terminate(nil)
        }
    }

    func reloadServerFromUI() {
        CLICommandRunner.reloadServer()
    }

    func showSettings() {
        windowManager.showSettings(viewModel: viewModel)
    }

    func showOnboarding() {
        windowManager.showOnboarding(viewModel: viewModel)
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
