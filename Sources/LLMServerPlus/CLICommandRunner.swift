import Foundation
import LLMServerCLI
import LLMServerModels
import Inference
import Providers
import ServerCore
import os.log

enum CLICommandRunner {
    struct EmbeddedServerHandle: Sendable {
        let config: ServerConfig
        let server: LLMServer
        let mcpService: MCPServiceManager?
    }

    static func run() async {
        let command = CLI.parse(CommandLine.arguments)

        switch command {
        case .help:
            print(CLI.helpText)

        case .serve(let port, let modelsDir, let expose, let maxConcurrentSlots, let maxQueueDepth):
            let config = loadConfig(port: port, modelsDir: modelsDir, expose: expose,
                                    maxConcurrentSlots: maxConcurrentSlots, maxQueueDepth: maxQueueDepth)
            do {
                let handle = try await startEmbeddedServer(config: config)
                print("LLMServerPlus running on http://localhost:\(handle.config.port)")
                print("Models directory: \(handle.config.modelsDirectory)")
                installSIGHUPHandler(server: handle.server, initialPort: handle.config.port, initialHost: handle.config.listenHost)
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

        case .stress(let modelsDir, let models, let cooldownSeconds):
            let config = loadConfig(port: nil, modelsDir: modelsDir)
            await runStress(models: models, config: config, cooldownSeconds: cooldownSeconds)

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
            await showStatus()

        case .reload:
            await reloadServer()

        case .stop:
            await stopServer()
        }
    }

    // MARK: - Server bootstrap

    static func installSIGHUPHandler(server: LLMServer, initialPort: Int, initialHost: String) {
        signal(SIGHUP, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGHUP, queue: .global())
        source.setEventHandler {
            Task {
                print("Received SIGHUP — reloading config...")
                let newConfig = loadConfig(port: initialPort, modelsDir: nil, expose: initialHost == "0.0.0.0")
                let providers = buildProviders(from: newConfig)
                let localService = MLXService(
                    modelsDirectory: newConfig.modelsDirectory,
                    maxConcurrentInferenceSlots: newConfig.maxConcurrentInferenceSlots,
                    maxInferenceQueueDepth: newConfig.maxInferenceQueueDepth,
                    idleTimeoutSeconds: newConfig.modelIdleTimeoutSeconds,
                    maxCachedModels: newConfig.maxCachedModels
                )
                let service: any ModelService = providers.isEmpty
                    ? localService
                    : ModelServiceRouter(localService: localService, providers: providers)
                let mcpService: MCPServiceManager? = newConfig.mcpEnabled
                    ? MCPServiceManager(modelService: service, configuredServers: newConfig.mcpServers)
                    : nil
                if let mcpService {
                    await mcpService.refreshServers(newConfig.mcpServers)
                }
                await server.applyReload(
                    config: newConfig,
                    mcpService: mcpService,
                    modelService: service,
                    remoteModelLister: buildRemoteLister(from: providers)
                )
                print("Config reloaded.")
            }
        }
        source.resume()
    }

    static func loadConfig(port: Int?, modelsDir: String?, expose: Bool = false,
                           maxConcurrentSlots: Int? = nil, maxQueueDepth: Int? = nil) -> ServerConfig {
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
        if let slots = maxConcurrentSlots { config = config.with(maxConcurrentInferenceSlots: slots) }
        if let depth = maxQueueDepth { config = config.with(maxInferenceQueueDepth: depth) }
        return config
    }

    static func startServer(config: ServerConfig) async throws -> DetachedServerHandle {
        try await DetachedServerController.launchDetachedServer(
            config: config,
            executablePath: CommandLine.arguments[0],
            environment: ProcessInfo.processInfo.environment
        )
    }

    static func isDetachedServerRunning() -> Bool {
        false
    }

    static func startEmbeddedServer(config: ServerConfig) async throws -> EmbeddedServerHandle {
        let localService = MLXService(
            modelsDirectory: config.modelsDirectory,
            maxConcurrentInferenceSlots: config.maxConcurrentInferenceSlots,
            maxInferenceQueueDepth: config.maxInferenceQueueDepth,
            idleTimeoutSeconds: config.modelIdleTimeoutSeconds,
            maxCachedModels: config.maxCachedModels
        )
        let providers = buildProviders(from: config)
        let service: any ModelService = providers.isEmpty
            ? localService
            : ModelServiceRouter(localService: localService, providers: providers)
        let mcpService: MCPServiceManager? = config.mcpEnabled
            ? MCPServiceManager(modelService: service, configuredServers: config.mcpServers)
            : nil

        if !providers.isEmpty {
            print("Remote providers: \(providers.keys.sorted().joined(separator: ", "))")
        }

        if let mcpService {
            await mcpService.refreshServers(config.mcpServers)
            do {
                try await mcpService.startStdioServer()
            } catch {
                os_log(.error, "MCP stdio server failed to start: %{public}@", error.localizedDescription)
            }
        }

        let modelServiceFactory: @Sendable (ServerConfig) async -> any ModelService = { newConfig in
            let newLocalService = MLXService(
                modelsDirectory: newConfig.modelsDirectory,
                maxConcurrentInferenceSlots: newConfig.maxConcurrentInferenceSlots,
                maxInferenceQueueDepth: newConfig.maxInferenceQueueDepth,
                idleTimeoutSeconds: newConfig.modelIdleTimeoutSeconds,
                maxCachedModels: newConfig.maxCachedModels
            )
            let newProviders = buildProviders(from: newConfig)
            return newProviders.isEmpty
                ? newLocalService
                : ModelServiceRouter(localService: newLocalService, providers: newProviders)
        }

        let localModelListerFactory: @Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]) = { newConfig in
            let newLocalService = MLXService(
                modelsDirectory: newConfig.modelsDirectory,
                maxConcurrentInferenceSlots: newConfig.maxConcurrentInferenceSlots,
                maxInferenceQueueDepth: newConfig.maxInferenceQueueDepth,
                idleTimeoutSeconds: newConfig.modelIdleTimeoutSeconds,
                maxCachedModels: newConfig.maxCachedModels
            )
            return { await newLocalService.listModels() }
        }

        let remoteModelListerFactory: @Sendable (ServerConfig) async -> (@Sendable () async -> [ModelInfo]) = { newConfig in
            let newProviders = buildProviders(from: newConfig)
            return buildRemoteLister(from: newProviders)
        }

        let server = LLMServer(
            config: config,
            modelService: service,
            mcpService: mcpService,
            localModelLister: { await localService.listModels() },
            remoteModelLister: buildRemoteLister(from: providers),
            modelServiceFactory: modelServiceFactory,
            localModelListerFactory: localModelListerFactory,
            remoteModelListerFactory: remoteModelListerFactory
        )
        let actualPort = try await server.start()
        return EmbeddedServerHandle(config: config.with(port: actualPort), server: server, mcpService: mcpService)
    }

    private static func runStress(models: [String], config: ServerConfig, cooldownSeconds: Double) async {
        let discovery = ModelDiscovery()
        let available = discovery.scanModels(at: config.modelsDirectory).map(\.id)
        let targets = models.isEmpty ? available : models
        let service = MLXService(modelsDirectory: config.modelsDirectory)

        for model in targets {
            guard available.contains(model) else {
                print("Skipping unknown model: \(model)")
                continue
            }

            do {
                let response = try await service.completeChat(request: .init(
                    model: model,
                    messages: [.init(role: "user", content: .text("Reply with the single word OK."))],
                    maxTokens: 8,
                    temperature: 0,
                    stop: ["DONE"]
                ))
                let content: String
                switch response.choices.first?.message.content {
                case .text(let text):
                    content = text
                case .parts(let parts):
                    content = parts.compactMap(\.text).joined(separator: "\n")
                case .none:
                    content = ""
                }
                print("[stress] \(model): ok :: \(content.prefix(80))")
            } catch {
                print("[stress] \(model): error :: \(error.localizedDescription)")
            }

            if cooldownSeconds > 0 {
                try? await Task.sleep(for: .seconds(cooldownSeconds))
            }
        }
    }

    static func buildRemoteLister(from providers: [String: any ProviderService]) -> @Sendable () async -> [ModelInfo] {
        return {
            await withTaskGroup(of: [ModelInfo].self) { group in
                for provider in providers.values {
                    group.addTask { (try? await provider.listModels()) ?? [] }
                }
                var all: [ModelInfo] = []
                for await models in group { all.append(contentsOf: models) }
                return all.sorted { $0.id < $1.id }
            }
        }
    }

    static func buildProviders(from config: ServerConfig) -> [String: any ProviderService] {
        var result: [String: any ProviderService] = [:]
        for providerConfig in config.providers where providerConfig.enabled {
            guard let apiKey = providerConfig.resolvedAPIKey(), !apiKey.isEmpty else {
                print("Warning: No API key configured for provider '\(providerConfig.name)', skipping")
                continue
            }
            switch providerConfig.name {
            case "openai":
                result["openai"] = OpenAIProvider(baseURL: providerConfig.baseURL, apiKey: apiKey)
            case "gemini":
                result["gemini"] = GeminiProvider(baseURL: providerConfig.baseURL, apiKey: apiKey)
            case "anthropic":
                result["anthropic"] = AnthropicProvider(baseURL: providerConfig.baseURL, apiKey: apiKey)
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

    // MARK: - Status / stop

    static func showStatus() async {
        let config = loadConfig(port: nil, modelsDir: nil)
        let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
        let running = await getEndpoint(host: host, port: config.port, path: "/health")
        if running {
            print("Status: running")
            print("  Host: \(host)")
            print("  Port: \(config.port)")
        } else {
            print("Status: stopped")
        }
    }

    static func stopServer() async {
        let config = loadConfig(port: nil, modelsDir: nil)
        let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
        if await postManagementEndpoint(host: host, port: config.port, path: "/v1/shutdown") {
            print("Server stopped.")
        } else {
            print("Server is not running.")
        }
    }

    static func reloadServer() async {
        let config = loadConfig(port: nil, modelsDir: nil)
        let host = config.listenHost == "0.0.0.0" ? "127.0.0.1" : config.listenHost
        if await postManagementEndpoint(host: host, port: config.port, path: "/v1/reload") {
            print("Config reloaded.")
        } else {
            print("Server is not running.")
        }
    }

    @discardableResult
    private static func getEndpoint(host: String, port: Int, path: String) async -> Bool {
        guard let url = URL(string: "http://\(host):\(port)\(path)") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "GET"
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        if let code = (response as? HTTPURLResponse)?.statusCode { return (200..<300).contains(code) }
        return false
    }

    @discardableResult
    private static func postManagementEndpoint(host: String, port: Int, path: String) async -> Bool {
        guard let url = URL(string: "http://\(host):\(port)\(path)") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "POST"
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        if let code = (response as? HTTPURLResponse)?.statusCode { return (200..<300).contains(code) }
        return false
    }

    // MARK: - Provider management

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
                let hasKey = p.resolvedAPIKey() != nil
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
        var config = (try? ServerConfig.load().get()) ?? ServerConfig()
        let providerConfig = RemoteProviderConfig.custom(name: name, baseURL: url, apiKey: key)
        var providers = config.providers.filter { $0.name != name }
        providers.append(providerConfig)
        config = config.with(providers: providers)
        do {
            try config.save()
            print("Provider '\(name)' added successfully.")
            print("  URL: \(url)")
            print("  Key: stored in config")
            print("  Models will be available as: \(name)/<model-id>")
        } catch {
            print("Error adding provider: \(error)")
        }
    }

    static func removeProvider(name: String) {
        var config = (try? ServerConfig.load().get()) ?? ServerConfig()
        let count = config.providers.count
        config = config.with(providers: config.providers.filter { $0.name != name })
        if config.providers.count == count {
            print("Provider '\(name)' not found.")
            return
        }
        do {
            try config.save()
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
        guard let apiKey = providerConfig.resolvedAPIKey(), !apiKey.isEmpty else {
            print("No API key configured for '\(name)'. Use 'llmserverplus provider add \(name) ...' to configure.")
            return
        }
        print("Testing provider '\(name)' (\(providerConfig.baseURL))...")
        let provider: any ProviderService = switch name {
        case "gemini":  GeminiProvider(baseURL: providerConfig.baseURL, apiKey: apiKey)
        case "anthropic": AnthropicProvider(baseURL: providerConfig.baseURL, apiKey: apiKey)
        default: OpenAIProvider(baseURL: providerConfig.baseURL, apiKey: apiKey, name: name)
        }
        do {
            let models = try await provider.listModels()
            print("Connected. \(models.count) models available:")
            for model in models.prefix(10) { print("  \(model.id)") }
            if models.count > 10 { print("  ... and \(models.count - 10) more") }
        } catch {
            print("Connection failed: \(error)")
        }
    }

    // MARK: - MCP management

    static func listMCPServers() {
        let config = (try? ServerConfig.load().get()) ?? ServerConfig()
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
