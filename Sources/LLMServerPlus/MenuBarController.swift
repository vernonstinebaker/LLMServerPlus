import AppKit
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
    private var refreshTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?

    init() {
        self.viewModel = MenuBarViewModel(
            processStatus: { pid in
                ServerProcessState.isProcessRunning(pid)
            },
            openPath: { path in
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            },
            revealPath: { path in
                let targetURL = URL(fileURLWithPath: path)
                let directoryURL = targetURL.deletingLastPathComponent()
                if !FileManager.default.fileExists(atPath: directoryURL.path) {
                    try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
                }
                if FileManager.default.fileExists(atPath: targetURL.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([targetURL])
                } else {
                    NSWorkspace.shared.open(directoryURL)
                }
            },
            quitAction: {
                NSApplication.shared.terminate(nil)
            },
            diagnosticsProvider: { config in
                await MenuBarController.loadRuntimeDiagnostics(config: config)
            }
        )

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
    }

    deinit {
        startTask?.cancel()
        refreshTask?.cancel()
    }

    nonisolated private static func loadRuntimeDiagnostics(config: ServerConfig) async -> RuntimeDiagnostics {
        await MenuBarViewModel.loadRuntimeDiagnostics(config: config)
    }

    nonisolated private static func startServerDetached(config: ServerConfig) async throws -> DetachedServerHandle {
        try await CLICommandRunner.startServer(config: config)
    }

    func stopServer() async {
        viewModel.setBusy(true)
        defer { viewModel.setBusy(false) }
        await runtime.stop()
        viewModel.refreshStatus()
        await viewModel.refreshDiagnostics()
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

        do {
            try viewModel.saveSettings()
        } catch {
            viewModel.lastError = error.localizedDescription
            viewModel.setBusy(false)
            return
        }

        let config = viewModel.config
        startTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }

            do {
                let handle = try await Self.startServerDetached(config: config)
                try Task.checkCancellation()
                await self.runtime.install(handle)

                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.viewModel.refreshStatus()
                    await self.viewModel.refreshDiagnostics()
                    self.startTask = nil
                    self.viewModel.setBusy(false)
                }
            } catch is CancellationError {
                await MainActor.run {
                    self.startTask = nil
                    self.viewModel.setBusy(false)
                }
            } catch {
                await MainActor.run {
                    self.viewModel.lastError = error.localizedDescription
                    self.startTask = nil
                    self.viewModel.setBusy(false)
                }
            }
        }
    }

    func stopServerFromUI() {
        Task { @MainActor in
            await self.stopServer()
        }
    }
}

private actor ManagedRuntimeController {
    private var handle: DetachedServerHandle?

    func install(_ handle: DetachedServerHandle) {
        self.handle = handle
    }

    func stop() async {
        guard let handle else {
            return
        }
        await handle.stop()
        self.handle = nil
    }
}
