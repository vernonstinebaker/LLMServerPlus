import Foundation

public extension MenuBarViewModel {
    func startDiagnosticsPolling(interval: Duration = .seconds(10)) {
        setStatusPanelPolling(true, interval: interval)
    }

    func stopDiagnosticsPolling() {
        setStatusPanelPolling(false)
    }

    var isDiagnosticsPolling: Bool {
        pollingTask != nil
    }

    var isInsightsPolling: Bool {
        insightsPollingTask != nil
    }

    var isHealthPolling: Bool {
        healthPollingTask != nil
    }

    func setStatusPanelPolling(_ enabled: Bool, interval: Duration = .seconds(10)) {
        statusPanelWantsPolling = enabled
        if enabled {
            pollingInterval = interval
        }
        updateDiagnosticsPolling()
    }

    func setSettingsPolling(_ enabled: Bool, interval: Duration = .seconds(10)) {
        settingsWantsPolling = enabled
        if enabled {
            pollingInterval = interval
        }
        updateDiagnosticsPolling()
    }

    func configureDiagnostics(for tab: SettingsTab) {
        switch tab {
        case .dashboard, .providers, .mcp, .insights:
            setSettingsPolling(true)
        case .server, .models:
            setSettingsPolling(false)
        }
        setInsightsPolling(tab == .insights)
    }

    func setInsightsPolling(_ enabled: Bool, interval: Duration = .seconds(5)) {
        insightsWantsPolling = enabled
        if enabled {
            insightsPollingInterval = interval
        }
        updateInsightsPolling()
    }

    func setHealthPolling(_ enabled: Bool, interval: Duration = .seconds(30)) {
        healthWantsPolling = enabled
        if enabled {
            healthPollingInterval = interval
        }
        updateHealthPolling()
    }

    private func updateDiagnosticsPolling() {
        let shouldPoll = statusPanelWantsPolling || settingsWantsPolling
        if shouldPoll {
            if pollingTask == nil {
                startDiagnosticsPollingLoop(interval: pollingInterval)
            }
        } else {
            pollingTask?.cancel()
            pollingTask = nil
        }
    }

    private func startDiagnosticsPollingLoop(interval: Duration) {
        pollingTask?.cancel()
        pollingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await refreshModelCounts()
            if endpointReachable {
                await refreshMCPDiagnostics(forceConnect: false)
            }
            while !Task.isCancelled {
                await refreshModelCounts()
                await refreshProviderDiagnostics()
                if endpointReachable {
                    await refreshMCPDiagnostics(forceConnect: false)
                }
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func updateInsightsPolling() {
        if insightsWantsPolling {
            if insightsPollingTask == nil {
                startInsightsPollingLoop(interval: insightsPollingInterval)
            }
        } else {
            insightsPollingTask?.cancel()
            insightsPollingTask = nil
        }
    }

    private func startInsightsPollingLoop(interval: Duration) {
        insightsPollingTask?.cancel()
        insightsPollingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await fetchLog()
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                await fetchLog()
            }
        }
    }

    private func updateHealthPolling() {
        if healthWantsPolling {
            if healthPollingTask == nil {
                startHealthPollingLoop(interval: healthPollingInterval)
            }
        } else {
            healthPollingTask?.cancel()
            healthPollingTask = nil
        }
    }

    private func startHealthPollingLoop(interval: Duration) {
        healthPollingTask?.cancel()
        healthPollingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await refreshEndpointReachability()
            await refreshDiagnostics()
            if endpointReachable {
                await refreshMCPDiagnostics()
            }
            var tickCount = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                await refreshEndpointReachability()
                tickCount += 1
                if tickCount % 10 == 0 {
                    await refreshProviderDiagnostics()
                }
            }
        }
    }
}
