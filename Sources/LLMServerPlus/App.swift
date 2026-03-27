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
            ApplicationRuntime.runCLIFromMain()
            return
        }

        LLMServerPlusMenuBarApp.main()
    }

    private static func isCLIInvocation(arguments: [String]) -> Bool {
        arguments.dropFirst().contains { !$0.hasPrefix("-psn_") }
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

enum ApplicationRuntime {
    struct RuntimeServerHandle: Sendable {
        let config: ServerConfig
        let server: LLMServer
        let mcpService: MCPServiceManager?
    }

    static func runCLIFromMain() {
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            await runCLI()
            semaphore.signal()
        }
        semaphore.wait()
    }

    static func runCLI() async {
        let command = CLI.parse(CommandLine.arguments)

        switch command {
        case .help:
            print(CLI.helpText)

        case .serve(let port, let modelsDir, let expose):
            let config = loadConfig(port: port, modelsDir: modelsDir, expose: expose)
            do {
                let runtime = try await startRuntimeServer(config: config)
                defer { try? ServerProcessState.remove() }
                print("LLMServerPlus running on http://localhost:\(runtime.config.port)")
                print("Models directory: \(runtime.config.modelsDirectory)")
                while true {
                    try? await Task.sleep(for: .seconds(3600))
                }
            } catch {
                print("Server error: \(error)")
            }

        case .list(let modelsDir):
            let config = loadConfig(port: nil, modelsDir: modelsDir)
            let discovery = ModelDiscovery()
            let models = discovery.scanModels(at: config.modelsDirectory)
            if models.isEmpty {
                print("No models found in \(config.modelsDirectory)")
            } else {
                print("Available models (\(models.count)):")
                for model in models {
                    let sizeMB = Double(model.sizeBytes) / (1024 * 1024)
                    print("  \(model.id) (\(String(format: "%.0f", sizeMB)) MB)")
                }
            }

        case .providers:
            listProviders()

        case .providerAdd(let name, let url, let key):
            addProvider(name: name, url: url, key: key)

        case .providerRemove(let name):
            removeProvider(name: name)

        case .providerTest(let name):
            await testProvider(name: name)

        case .mcpServers:
            listMCPServers()

        case .mcpAddStdio(let name, let command, let args, let env):
            addMCPStdioServer(name: name, command: command, args: args, env: env)

        case .mcpAddHTTP(let name, let url, let headers):
            addMCPHTTPServer(name: name, url: url, headers: headers)

        case .mcpRemove(let name):
            removeMCPServer(name: name)

        case .status:
            showStatus()

        case .stop:
            stopServer()
        }
    }

    static func loadConfig(port: Int?, modelsDir: String?, expose: Bool = false) -> ServerConfig {
        var config: ServerConfig
        switch ServerConfig.load() {
        case .success(let c): config = c
        case .failure(let error):
            print("Warning: Could not load config: \(error)")
            config = ServerConfig()
        }
        if let envModelsDirectory = ProcessInfo.processInfo.environment["LLM_MODELS_DIR"], !envModelsDirectory.isEmpty {
            config = config.with(modelsDirectory: (envModelsDirectory as NSString).expandingTildeInPath)
        }
        if let port { config = config.with(port: port) }
        if let modelsDir { config = config.with(modelsDirectory: modelsDir) }
        if expose { config = config.with(listenHost: "0.0.0.0") }
        return config
    }

    static func startRuntimeServer(config: ServerConfig) async throws -> RuntimeServerHandle {
        let localService = MLXService(modelsDirectory: config.modelsDirectory)
        let providers = buildProviders(from: config)
        let service: any ModelService = providers.isEmpty
            ? localService
            : ModelServiceRouter(localService: localService, providers: providers)
        let mcpService: MCPServiceManager? = config.mcpEnabled ? MCPServiceManager(modelService: service, configuredServers: config.mcpServers) : nil

        if !providers.isEmpty {
            print("Remote providers: \(providers.keys.joined(separator: ", "))")
        }

        if let mcpService {
            await mcpService.refreshServers(config.mcpServers)
            try? await mcpService.startStdioServer()
        }

        let server = LLMServer(config: config, modelService: service, mcpService: mcpService)
        let actualPort = try await server.start()
        try ServerProcessState(
            pid: getpid(),
            host: config.listenHost,
            port: actualPort,
            modelsDirectory: config.modelsDirectory
        ).save()
        return RuntimeServerHandle(config: config.with(port: actualPort), server: server, mcpService: mcpService)
    }

    static func showStatus() {
        switch ServerProcessState.load() {
        case .success(let state):
            if ServerProcessState.isProcessRunning(state.pid) {
                print("Status: running")
                print("  PID: \(state.pid)")
                print("  Host: \(state.host)")
                print("  Port: \(state.port)")
                print("  Models: \(state.modelsDirectory)")
            } else {
                try? ServerProcessState.remove()
                print("Status: stopped")
            }
        case .failure:
            print("Status: stopped")
        }
    }

    static func stopServer() {
        switch ServerProcessState.load() {
        case .success(let state):
            guard ServerProcessState.isProcessRunning(state.pid) else {
                try? ServerProcessState.remove()
                print("Server is not running.")
                return
            }

            if kill(state.pid, SIGTERM) == 0 {
                print("Sent stop signal to server process \(state.pid).")
            } else {
                print("Failed to stop server process \(state.pid).")
            }
        case .failure:
            print("Server is not running.")
        }
    }

    static func buildProviders(from config: ServerConfig) -> [String: any ProviderService] {
        var result: [String: any ProviderService] = [:]
        for providerConfig in config.providers where providerConfig.enabled {
            guard let apiKey = try? ProviderKeychain.retrieve(for: providerConfig.apiKeyRef) else {
                print("Warning: No API key found for provider '\(providerConfig.name)', skipping")
                continue
            }
            switch providerConfig.name {
            case "openai":
                result["openai"] = OpenAIProvider(baseURL: providerConfig.baseURL, apiKey: apiKey)
            case "gemini":
                result["gemini"] = GeminiProvider(baseURL: providerConfig.baseURL, apiKey: apiKey)
            default:
                result[providerConfig.name] = OpenAIProvider(
                    baseURL: providerConfig.baseURL,
                    apiKey: apiKey,
                    name: providerConfig.name
                )
            }
        }
        return result
    }

    static func listProviders() {
        switch ServerConfig.load() {
        case .success(let config):
            if config.providers.isEmpty {
                print("No providers configured.")
                print("Add one: llmserverplus provider add openai https://api.openai.com/v1 sk-...")
                return
            }
            print("Configured providers:")
            for p in config.providers {
                let hasKey = ProviderKeychain.exists(for: p.apiKeyRef)
                let status = p.enabled ? (hasKey ? "ready" : "no key") : "disabled"
                print("  \(p.name) — \(p.baseURL) [\(status)]")
            }
        case .failure(let error):
            print("Error loading config: \(error)")
        }
    }

    static func addProvider(name: String, url: String, key: String) {
        guard !key.isEmpty else {
            print("Error: API key is required. Usage: llmserverplus provider add \(name) <url> <key>")
            return
        }

        var config: ServerConfig
        switch ServerConfig.load() {
        case .success(let c): config = c
        case .failure: config = ServerConfig()
        }

        let providerConfig = RemoteProviderConfig.custom(name: name, baseURL: url)
        var providers = config.providers.filter { $0.name != name }
        providers.append(providerConfig)
        config = config.with(providers: providers)

        do {
            try config.save()
            try ProviderKeychain.store(key, for: name)
            print("Provider '\(name)' added successfully.")
            print("  URL: \(url)")
            print("  Key: stored in Keychain")
            print("  Models will be available as: \(name)/<model-id>")
        } catch {
            print("Error adding provider: \(error)")
        }
    }

    static func removeProvider(name: String) {
        var config: ServerConfig
        switch ServerConfig.load() {
        case .success(let c): config = c
        case .failure: config = ServerConfig()
        }

        let count = config.providers.count
        config = config.with(providers: config.providers.filter { $0.name != name })

        if config.providers.count == count {
            print("Provider '\(name)' not found.")
            return
        }

        do {
            try config.save()
            try? ProviderKeychain.delete(for: name)
            print("Provider '\(name)' removed.")
        } catch {
            print("Error removing provider: \(error)")
        }
    }

    static func testProvider(name: String) async {
        let config: ServerConfig
        switch ServerConfig.load() {
        case .success(let c): config = c
        case .failure(let error):
            print("Error loading config: \(error)")
            return
        }

        guard let providerConfig = config.providers.first(where: { $0.name == name }) else {
            print("Provider '\(name)' not found. Use 'llmserverplus providers' to list.")
            return
        }

        guard let apiKey = try? ProviderKeychain.retrieve(for: providerConfig.apiKeyRef) else {
            print("No API key stored for '\(name)'. Use 'llmserverplus provider add \(name) ...' to configure.")
            return
        }

        print("Testing provider '\(name)' (\(providerConfig.baseURL))...")

        let provider: any ProviderService
        switch name {
        case "gemini":
            provider = GeminiProvider(baseURL: providerConfig.baseURL, apiKey: apiKey)
        default:
            provider = OpenAIProvider(baseURL: providerConfig.baseURL, apiKey: apiKey, name: name)
        }

        do {
            let models = try await provider.listModels()
            print("Connected. \(models.count) models available:")
            for model in models.prefix(10) {
                print("  \(model.id)")
            }
            if models.count > 10 {
                print("  ... and \(models.count - 10) more")
            }
        } catch {
            print("Connection failed: \(error)")
        }
    }

    static func listMCPServers() {
        let config: ServerConfig
        switch ServerConfig.load() {
        case .success(let loaded):
            config = loaded
        case .failure(let error):
            print("Error loading config: \(error)")
            return
        }

        if config.mcpServers.isEmpty {
            print("No MCP servers configured.")
            return
        }

        print("Configured MCP servers:")
        for server in config.mcpServers {
            switch server.transport {
            case .stdio:
                print("  \(server.name) [stdio] \(server.command ?? "<missing-command>")")
            case .streamableHTTP:
                print("  \(server.name) [http] \(server.url ?? "<missing-url>")")
            }
        }
    }

    static func addMCPStdioServer(name: String, command: String, args: [String], env: [String: String]) {
        var config = (try? ServerConfig.load().get()) ?? ServerConfig()
        var servers = config.mcpServers.filter { $0.name != name }
        let expandedCommand = (command as NSString).expandingTildeInPath
        servers.append(MCPServerConfig(name: name, transport: .stdio, command: expandedCommand, arguments: args, environment: env))
        config = config.with(mcpEnabled: true, mcpServers: servers)
        do {
            try config.save()
            print("Added MCP stdio server '\(name)'.")
        } catch {
            print("Error saving MCP config: \(error)")
        }
    }

    static func addMCPHTTPServer(name: String, url: String, headers: [String: String]) {
        var config = (try? ServerConfig.load().get()) ?? ServerConfig()
        var servers = config.mcpServers.filter { $0.name != name }
        servers.append(MCPServerConfig(name: name, transport: .streamableHTTP, url: url, headers: headers))
        config = config.with(mcpEnabled: true, mcpServers: servers)
        do {
            try config.save()
            print("Added MCP HTTP server '\(name)'.")
        } catch {
            print("Error saving MCP config: \(error)")
        }
    }

    static func removeMCPServer(name: String) {
        var config = (try? ServerConfig.load().get()) ?? ServerConfig()
        let oldCount = config.mcpServers.count
        config = config.with(mcpServers: config.mcpServers.filter { $0.name != name })
        if config.mcpServers.count == oldCount {
            print("MCP server '\(name)' not found.")
            return
        }
        if config.mcpServers.isEmpty {
            config = config.with(mcpEnabled: false)
        }
        do {
            try config.save()
            print("Removed MCP server '\(name)'.")
        } catch {
            print("Error saving MCP config: \(error)")
        }
    }
}
