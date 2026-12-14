import Foundation
import Inference
import LLMServerCLI
import LLMServerModels
import Providers
import ServerCore

enum CLICommandRunner {
    static func run() async {
        switch CLI.parse(CommandLine.arguments) {
        case .help:
            print(CLI.helpText)
        case let .serve(port, modelsDir, expose, maxConcurrentSlots, maxQueueDepth, wiredLimitMB):
            let config = loadConfig(
                serveOptions: ServeConfigOptions(
                    port: port,
                    modelsDir: modelsDir,
                    expose: expose,
                    maxConcurrentSlots: maxConcurrentSlots,
                    maxQueueDepth: maxQueueDepth,
                    wiredLimitMB: wiredLimitMB
                )
            )
            await runServe(config: config)
        case let .list(modelsDir, validate):
            runList(modelsDir: modelsDir, validate: validate)
        case let .stress(modelsDir, models, cooldownSeconds):
            let config = loadConfig(serveOptions: ServeConfigOptions(modelsDir: modelsDir))
            await runStress(models: models, config: config, cooldownSeconds: cooldownSeconds)
        case let .provider(subcommand):
            await runProvider(subcommand)
        case let .mcp(subcommand):
            await runMCP(subcommand)
        case .status:
            await showStatus()
        case .reload:
            await reloadServer()
        case .stop:
            await stopServer()
        }
    }

    private static func runProvider(_ command: CLI.ProviderCommand) async {
        switch command {
        case .list:
            listProviders()
        case let .add(name, url, key):
            addProvider(name: name, url: url, key: key)
        case let .remove(name):
            removeProvider(name: name)
        case let .test(name):
            await testProvider(name: name)
        }
    }

    private static func runMCP(_ command: CLI.MCPCommand) async {
        switch command {
        case .list:
            listMCPServers()
        case let .addStdio(name, command, args, env):
            addMCPStdioServer(name: name, command: command, args: args, env: env)
        case let .addHTTP(name, url, headers):
            addMCPHTTPServer(name: name, url: url, headers: headers)
        case let .remove(name):
            removeMCPServer(name: name)
        case .bridge:
            await runMCPBridge()
        }
    }

    private static func runList(modelsDir: String?, validate: Bool) {
        let config = loadConfig(serveOptions: ServeConfigOptions(modelsDir: modelsDir))
        let detail: ModelScanDetail = validate ? .full : .listing
        let models = ModelDiscovery().scanModels(at: config.modelsDirectory, detail: detail)
        if models.isEmpty {
            print("No models found in \(config.modelsDirectory)")
            return
        }
        print("Available models (\(models.count)):")
        for model in models {
            let sizeMB = Double(model.sizeBytes) / (1024 * 1024)
            var line = "  \(model.id) (\(String(format: "%.0f", sizeMB)) MB)"
            if let reason = model.capabilities.unsupportedReason {
                line += " [unsupported: \(reason)]"
            }
            print(line)
        }
    }

    private static func runMCPBridge() async {
        do {
            let config = loadConfig()
            try await MCPBridgeCommand.run(config: config)
        } catch {
            print("Bridge error: \(error)")
        }
    }

    struct ServeConfigOptions {
        var port: Int?
        var modelsDir: String?
        var expose = false
        var maxConcurrentSlots: Int?
        var maxQueueDepth: Int?
        var wiredLimitMB: Int?
    }

    static func loadConfig(serveOptions: ServeConfigOptions = ServeConfigOptions()) -> ServerConfig {
        var config: ServerConfig
        switch ServerConfig.load() {
        case let .success(loaded): config = loaded
        case let .failure(error):
            print("Warning: Could not load config: \(error)")
            config = ServerConfig()
        }
        if let envDir = ProcessInfo.processInfo.environment["LLM_MODELS_DIR"], !envDir.isEmpty {
            config = config.with(modelsDirectory: (envDir as NSString).expandingTildeInPath)
        }
        return applyServeOverrides(serveOptions, to: config)
    }

    private static func applyServeOverrides(
        _ options: ServeConfigOptions,
        to config: ServerConfig
    ) -> ServerConfig {
        var updated = config
        if let port = options.port { updated = updated.with(port: port) }
        if let modelsDir = options.modelsDir { updated = updated.with(modelsDirectory: modelsDir) }
        if options.expose { updated = updated.with(listenHost: "0.0.0.0") }
        if let slots = options.maxConcurrentSlots {
            updated = updated.with(maxConcurrentInferenceSlots: slots)
        }
        if let depth = options.maxQueueDepth {
            updated = updated.with(maxInferenceQueueDepth: depth)
        }
        if let wired = options.wiredLimitMB { updated = updated.with(localWiredLimitMB: wired) }
        return updated
    }
}
