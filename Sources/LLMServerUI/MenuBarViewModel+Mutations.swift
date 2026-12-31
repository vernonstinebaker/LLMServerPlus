import AppKit
import Foundation
import LLMServerModels

public extension MenuBarViewModel {
    func resetToDefaults() throws {
        let defaults = ServerConfig(modelsDirectory: config.modelsDirectory)
        guard endpointReachable, configMutator != nil else {
            try store.saveConfig(defaults)
            config = defaults
            editableConfig = defaults
            lastError = nil
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await applyMutation(defaults)
                config = result
                editableConfig = result
                lastError = nil
                scheduleDiagnosticsRefresh()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func openConfigInFinder() {
        let path = store.configFilePath
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().path
        NSWorkspace.shared.selectFile(
            FileManager.default.fileExists(atPath: path) ? path : nil,
            inFileViewerRootedAtPath: dir
        )
    }

    func completeOnboarding(modelsDirectory: String, port: String, expose: Bool) async throws {
        editableConfig = editableConfig.with(
            port: Int(port),
            modelsDirectory: (modelsDirectory as NSString).expandingTildeInPath,
            listenHost: expose ? "0.0.0.0" : "127.0.0.1"
        )
        try await saveSettings()
        launchState.hasCompletedOnboarding = true
        try store.saveLaunchState(launchState)
    }

    func saveSettings() async throws {
        guard (1 ... 65535).contains(editableConfig.port) else {
            throw MenuBarViewModelError.invalidPort
        }

        let listenHost = editableConfig.listenHost.isEmpty ? "127.0.0.1" : editableConfig.listenHost
        let expandedModelsDir = (editableConfig.modelsDirectory as NSString).expandingTildeInPath
        let updated = editableConfig.with(modelsDirectory: expandedModelsDir, listenHost: listenHost)
        try updated.validateDiskCacheConfiguration()
        let result = try await applyMutation(updated)
        config = result
        editableConfig = result
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    func upsertProvider(
        editingName: String? = nil,
        name: String,
        baseURL: String,
        apiKey: String,
        env: [String: String],
        headers: [String: String] = [:],
        enabled: Bool
    ) async throws {
        guard !name.isEmpty, !baseURL.isEmpty else {
            throw MenuBarViewModelError.invalidProvider
        }
        let filteredEnv = env.filter { !$0.key.isEmpty }
        let existingProvider = config.providers.first { $0.name == (editingName ?? name) }
        let editingStoredSecretProvider = existingProvider?.hasInlineAPIKey == true
            || existingProvider?.hasStoredEnvValue == true
            || existingProvider?.apiKeyEnvironmentVariable != nil
        guard !apiKey.isEmpty || !filteredEnv.isEmpty || editingStoredSecretProvider else {
            throw MenuBarViewModelError.invalidProviderKey
        }
        var providers = config.providers.filter { $0.name != (editingName ?? name) }
        providers.append(RemoteProviderConfig(
            name: name,
            baseURL: baseURL,
            apiKey: apiKey.isEmpty ? nil : apiKey,
            env: filteredEnv,
            headers: headers.filter { !$0.key.isEmpty },
            enabled: enabled
        ))
        let result = try await applyMutation(config.with(providers: providers))
        config = result
        editableConfig = result
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    func moveProvider(fromOffsets: IndexSet, toOffset: Int) {
        var providers = config.providers
        providers.move(fromOffsets: fromOffsets, toOffset: toOffset)
        let updated = config.with(providers: providers)
        config = updated
        Task {
            do {
                let result = try await applyMutation(updated)
                await MainActor.run {
                    config = result
                    lastError = nil
                    scheduleDiagnosticsRefresh()
                }
            } catch {
                await MainActor.run { lastError = error.localizedDescription }
            }
        }
    }

    func removeProvider(name: String) async throws {
        let result = try await applyMutation(config.with(providers: config.providers.filter { $0.name != name }))
        config = result
        editableConfig = result
        lastError = nil
        scheduleDiagnosticsRefresh()
    }

    func upsertMCPServer(_ draft: MCPServerDraft) async throws {
        guard !draft.name.isEmpty else {
            throw MenuBarViewModelError.invalidMCPServer
        }
        let filteredEnv = draft.environment.filter { !$0.key.isEmpty }
        let filteredHeaders = draft.headers.filter { !$0.key.isEmpty }
        let prefix = draft.toolPrefix.isEmpty ? nil : draft.toolPrefix
        let server: MCPServerConfig
        switch draft.transport {
        case .stdio:
            guard !draft.command.isEmpty else {
                throw MenuBarViewModelError.invalidMCPServer
            }
            server = MCPServerConfig(
                name: draft.name,
                enabled: draft.enabled,
                transport: .stdio,
                command: (draft.command as NSString).expandingTildeInPath,
                arguments: draft.arguments,
                environment: filteredEnv,
                toolPrefix: prefix
            )
        case .streamableHTTP:
            guard !draft.url.isEmpty else {
                throw MenuBarViewModelError.invalidMCPServer
            }
            server = MCPServerConfig(
                name: draft.name,
                enabled: draft.enabled,
                transport: .streamableHTTP,
                environment: filteredEnv,
                url: draft.url,
                headers: filteredHeaders,
                toolPrefix: prefix
            )
        }
        var servers = config.mcpServers.filter { $0.name != (draft.editingName ?? draft.name) }
        servers.append(server)
        let result = try await applyMutation(config.with(mcpEnabled: true, mcpServers: servers))
        config = result
        editableConfig = editableConfig.with(mcpEnabled: result.mcpEnabled, mcpServers: result.mcpServers)
        lastError = nil
        mcpWarmupState = .unwarmed(generation: mcpWarmupState.generation)
        await refreshMCPDiagnostics(forceConnect: true)
    }

    func removeMCPServer(name: String) async throws {
        let servers = config.mcpServers.filter { $0.name != name }
        let result = try await applyMutation(
            config.with(mcpEnabled: !servers.isEmpty && config.mcpEnabled, mcpServers: servers)
        )
        config = result
        editableConfig = editableConfig.with(mcpEnabled: result.mcpEnabled, mcpServers: result.mcpServers)
        lastError = nil
        mcpWarmupState = .unwarmed(generation: mcpWarmupState.generation)
        await refreshMCPDiagnostics(forceConnect: true)
    }

    func unloadCachedModels() async {
        guard canUnloadCachedModels else { return }
        isBusy = true
        defer { isBusy = false }
        lastError = nil
        do {
            switch try await ServerAPIClient.unloadCachedModels(config: config) {
            case let .unloaded(result):
                if result?.unloaded.isEmpty != false {
                    lastError = nil
                }
                await refreshDiagnostics()
            case .inferenceActive:
                lastError = "Cannot unload models while inference is active"
            case let .failed(statusCode):
                lastError = "Failed to unload cached models (HTTP \(statusCode))"
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) async {
        if let toggle = launchAtLoginToggle {
            do {
                try await toggle(enabled)
            } catch {
                lastError = error.localizedDescription
                return
            }
        }
        launchState.launchAtLogin = enabled
        launchAtLoginEnabled = enabled
        try? store.saveLaunchState(launchState)
    }

    private func applyMutation(_ updated: ServerConfig) async throws -> ServerConfig {
        let previous = config
        try store.saveConfig(updated)
        if endpointReachable, let mutator = configMutator {
            do {
                let result = try await mutator(updated)
                try store.saveConfig(result)
                return result
            } catch {
                try? store.saveConfig(previous)
                throw MenuBarViewModelError.mutationFailed(error.localizedDescription)
            }
        }
        return updated
    }
}
