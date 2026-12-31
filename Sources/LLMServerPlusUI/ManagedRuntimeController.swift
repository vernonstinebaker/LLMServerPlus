import AppKit
import Foundation
import LLMServerCLI
import LLMServerModels
import ServiceManagement

actor ManagedRuntimeController {
    static let defaultStabilityWindow: Duration = .seconds(60)

    private var handle: DetachedServerHandle?
    private var generation: UInt64 = 0
    private var watchTask: Task<Void, Never>?
    private var stabilityTask: Task<Void, Never>?

    func install(
        _ handle: DetachedServerHandle,
        stabilityWindow: Duration = defaultStabilityWindow,
        onStable: @escaping @Sendable () -> Void = {},
        onUnexpectedTermination: @escaping @Sendable (Int32?) -> Void
    ) {
        watchTask?.cancel()
        stabilityTask?.cancel()
        generation &+= 1
        let currentGeneration = generation
        self.handle = handle
        stabilityTask = Task { [weak self] in
            do {
                try await Task.sleep(for: stabilityWindow)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            if await isCurrent(generation: currentGeneration) {
                onStable()
            }
        }
        watchTask = Task { [weak self] in
            await handle.waitForTermination()
            guard let self else { return }
            let wasUnexpected = await consumeHandleIfCurrent(generation: currentGeneration)
            if wasUnexpected {
                onUnexpectedTermination(handle.terminationStatus)
            }
        }
    }

    func stop() async {
        watchTask?.cancel()
        watchTask = nil
        stabilityTask?.cancel()
        stabilityTask = nil
        generation &+= 1
        guard let handle else { return }
        self.handle = nil
        await handle.stop()
    }

    private func isCurrent(generation expected: UInt64) -> Bool {
        handle != nil && generation == expected
    }

    private func consumeHandleIfCurrent(generation expected: UInt64) -> Bool {
        guard handle != nil, generation == expected else { return false }
        stabilityTask?.cancel()
        stabilityTask = nil
        handle = nil
        return true
    }
}

extension MenuBarController {
    func startServerFromUI() {
        startTask?.cancel()
        viewModel.lastError = nil
        viewModel.setBusy(true)

        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await performStartServer()
        }
    }

    private func performStartServer() async {
        let config = viewModel.config
        let probe = ServerPortProbe.availability(host: config.localHost, port: config.port)
        switch probe {
        case .addressInUse:
            viewModel.lastError = "Port \(config.port) is already in use. Stop the existing server or choose a different port."
            finishStartTask()
            return
        case .invalidAddress:
            viewModel.lastError = "Invalid bind address \(config.localHost):\(config.port)."
            finishStartTask()
            return
        case .available:
            break
        }

        do {
            let executablePath = Bundle.main.bundleURL
                .appendingPathComponent("Contents/MacOS/llmserverplus")
                .path
            let handle = try await DetachedServerController.launchDetachedServer(
                config: config,
                executablePath: executablePath,
                environment: ProcessInfo.processInfo.environment
            )
            do {
                try Task.checkCancellation()
            } catch {
                await handle.stop()
                throw error
            }
            await runtime.install(
                handle,
                onStable: { [weak self] in
                    Task { @MainActor [weak self] in self?.unexpectedRestartAttempts = 0 }
                },
                onUnexpectedTermination: { [weak self] exitStatus in
                    Task { @MainActor [weak self] in await self?.handleUnexpectedTermination(exitStatus) }
                }
            )
            await viewModel.refreshDiagnostics()
            if viewModel.endpointReachable {
                await viewModel.refreshMCPDiagnostics()
            }
            finishStartTask()
        } catch is CancellationError {
            finishStartTask()
        } catch {
            viewModel.lastError = error.localizedDescription
            finishStartTask()
        }
    }

    private func finishStartTask() {
        startTask = nil
        viewModel.setBusy(false)
    }

    private func handleUnexpectedTermination(_ exitStatus: Int32?) async {
        guard !viewModel.isBusy, !viewModel.needsOnboarding else { return }
        guard unexpectedRestartAttempts < ServerAutoStart.maxAttempts else {
            viewModel.lastError = "Server process exited repeatedly. Automatic restart stopped after \(ServerAutoStart.maxAttempts) attempts."
            return
        }
        unexpectedRestartAttempts += 1
        if let exitStatus {
            viewModel.lastError = "Server process exited unexpectedly (status \(exitStatus)). Retrying…"
        } else {
            viewModel.lastError = "Server process exited unexpectedly. Retrying…"
        }
        try? await Task.sleep(for: ServerAutoStart.unexpectedRestartDelay(attempt: unexpectedRestartAttempts))
        guard !Task.isCancelled, !viewModel.isBusy, !viewModel.needsOnboarding else { return }
        startServerFromUI()
    }

    func stopServerFromUI() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            viewModel.setBusy(true)
            await runtime.stop()
            if viewModel.endpointReachable {
                _ = await DetachedServerController.requestShutdown(config: viewModel.config)
            }
            await viewModel.refreshDiagnostics()
            viewModel.setBusy(false)
        }
    }

    func quitAndStopServerFromUI() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            viewModel.setBusy(true)
            await runtime.stop()
            if viewModel.endpointReachable {
                _ = await DetachedServerController.requestShutdown(config: viewModel.config)
            }
            quitWithoutDialog = true
            NSApplication.shared.terminate(nil)
        }
    }

    nonisolated static func toggleLaunchAtLogin(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            do {
                try service.register()
            } catch {
                throw LoginItemError.registrationFailed(error.localizedDescription)
            }
        } else {
            try? service.unregister()
        }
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
                return .terminateNow
            case .alertSecondButtonReturn:
                Task { @MainActor in
                    await controller.runtime.stop()
                    if controller.viewModel.endpointReachable {
                        _ = await DetachedServerController.requestShutdown(config: controller.viewModel.config)
                    }
                    NSApplication.shared.reply(toApplicationShouldTerminate: true)
                }
                return .terminateLater
            default:
                return .terminateCancel
            }
        }
    }
}
