import AppKit
import Combine
import Foundation
import LLMServerCLI
import LLMServerModels
import LLMServerUI
import ServiceManagement

@MainActor
final class MenuBarController: NSObject, ObservableObject, MenuBarActionPerforming, NSApplicationDelegate {
    let viewModel: MenuBarViewModel
    private let runtime = ManagedRuntimeController()
    private let windowManager = WindowManager()
    private var refreshTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var unexpectedRestartAttempts = 0
    private var cancellables = Set<AnyCancellable>()
    private var quitWithoutDialog = false

    override init() {
        let stopBox = ActionBox()
        let quitMenuBarBox = ActionBox()
        let quitAllBox = ActionBox()
        let vm = MenuBarViewModel(
            quitAction: {
                NSApplication.shared.terminate(nil)
            },
            stopServerAction: { stopBox.action?() },
            quitMenuBarAction: { quitMenuBarBox.action?() },
            quitAllAction: { quitAllBox.action?() },
            diagnosticsProvider: { config in
                await MenuBarViewModel.loadRuntimeDiagnostics(config: config, includeModels: false)
            },
            configMutator: { (config: ServerConfig) in
                guard let url = config.localURL(path: "/settings") else {
                    throw URLError(.badURL)
                }
                var request = config.authorizedRequest(url: url, method: "PUT", timeoutInterval: 15)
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
            },
            launchAtLoginToggle: Self.toggleLaunchAtLogin
        )
        viewModel = vm
        super.init()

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

        refreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await viewModel.refreshEndpointReachability()
            await viewModel.refreshDiagnostics()
            if viewModel.endpointReachable {
                await viewModel.refreshMCPDiagnostics()
            }

            var tickCount = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await viewModel.refreshEndpointReachability()
                tickCount += 1
                if tickCount % 10 == 0 {
                    await viewModel.refreshProviderDiagnostics()
                }
            }
        }

        Task { @MainActor [weak self] in
            await self?.autoStartServerIfNeeded()
        }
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
            if viewModel.endpointReachable {
                return
            }
            if attempt < ServerAutoStart.maxAttempts {
                try? await Task.sleep(for: ServerAutoStart.retryDelay)
            }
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
            let config = viewModel.config
            let probe = ServerPortProbe.availability(host: config.localHost, port: config.port)
            if probe == .addressInUse {
                viewModel.lastError = "Port \(config.port) is already in use. Stop the existing server or choose a different port."
                startTask = nil
                viewModel.setBusy(false)
                return
            }
            if probe == .invalidAddress {
                viewModel.lastError = "Invalid bind address \(config.localHost):\(config.port)."
                startTask = nil
                viewModel.setBusy(false)
                return
            }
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
                do {
                    try Task.checkCancellation()
                } catch {
                    await handle.stop()
                    throw error
                }
                await runtime.install(handle, onUnexpectedTermination: { [weak self] exitStatus in
                    Task { @MainActor [weak self] in await self?.handleUnexpectedTermination(exitStatus) }
                })
                unexpectedRestartAttempts = 0
                await viewModel.refreshDiagnostics()
                if viewModel.endpointReachable {
                    await viewModel.refreshMCPDiagnostics()
                }
                startTask = nil
                viewModel.setBusy(false)
            } catch is CancellationError {
                startTask = nil
                viewModel.setBusy(false)
            } catch {
                viewModel.lastError = error.localizedDescription
                startTask = nil
                viewModel.setBusy(false)
            }
        }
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

    func showSettings() {
        windowManager.showSettings(viewModel: viewModel)
    }

    func showOnboarding() {
        windowManager.showOnboarding(viewModel: viewModel)
    }

    private static func toggleLaunchAtLogin(_ enabled: Bool) throws {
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

private final class ActionBox {
    var action: (() -> Void)?
}

private actor ManagedRuntimeController {
    private var handle: DetachedServerHandle?
    private var watchTask: Task<Void, Never>?

    func install(_ handle: DetachedServerHandle, onUnexpectedTermination: @escaping @Sendable (Int32?) -> Void) {
        watchTask?.cancel()
        self.handle = handle
        watchTask = Task { [weak self] in
            await handle.waitForTermination()
            guard let self else { return }
            let wasUnexpected = await consumeHandleIfPresent()
            if wasUnexpected {
                onUnexpectedTermination(handle.terminationStatus)
            }
        }
    }

    func stop() async {
        watchTask?.cancel()
        watchTask = nil
        guard let h = handle else { return }
        handle = nil
        await h.stop()
    }

    private func consumeHandleIfPresent() -> Bool {
        guard handle != nil else { return false }
        handle = nil
        return true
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
