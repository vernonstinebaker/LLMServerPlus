import Foundation
import LLMServerModels
import Inference
import Providers
import ServerCore

@main
enum Entry {
    static func main() async {
        let command = CLI.parse(CommandLine.arguments)

        switch command {
        case .help:
            print(CLI.helpText)

        case .serve(let port, let modelsDir, _):
            let config = loadConfig(port: port, modelsDir: modelsDir)
            let localService = StubModelService(modelsDirectory: config.modelsDirectory)
            let providers = buildProviders(from: config)
            let service: any ModelService = providers.isEmpty
                ? localService
                : ModelServiceRouter(localService: localService, providers: providers)

            if !providers.isEmpty {
                print("Remote providers: \(providers.keys.joined(separator: ", "))")
            }

            let server = LLMServer(config: config, modelService: service)
            do {
                let actualPort = try await server.start()
                print("LLMServerPlus running on http://localhost:\(actualPort)")
                print("Models directory: \(config.modelsDirectory)")
                await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }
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

        case .status:
            print("Status: not yet implemented")

        case .stop:
            print("Stop: not yet implemented")
        }
    }

    // MARK: - Config

    private static func loadConfig(port: Int?, modelsDir: String?) -> ServerConfig {
        var config: ServerConfig
        switch ServerConfig.load() {
        case .success(let c): config = c
        case .failure(let error):
            print("Warning: Could not load config: \(error)")
            config = ServerConfig()
        }
        if let port { config = config.with(port: port) }
        if let modelsDir { config = config.with(modelsDirectory: modelsDir) }
        return config
    }

    // MARK: - Provider Management

    private static func buildProviders(from config: ServerConfig) -> [String: any ProviderService] {
        var result: [String: any ProviderService] = [:]
        for providerConfig in config.providers where providerConfig.enabled {
            guard let apiKey = try? ProviderKeychain.retrieve(for: providerConfig.name) else {
                print("Warning: No API key found for provider '\(providerConfig.name)', skipping")
                continue
            }
            switch providerConfig.name {
            case "openai":
                result["openai"] = OpenAIProvider(baseURL: providerConfig.baseURL, apiKey: apiKey)
            case "gemini":
                result["gemini"] = GeminiProvider(baseURL: providerConfig.baseURL, apiKey: apiKey)
            default:
                // Custom providers default to OpenAI-compatible
                result[providerConfig.name] = OpenAIProvider(
                    baseURL: providerConfig.baseURL,
                    apiKey: apiKey,
                    name: providerConfig.name
                )
            }
        }
        return result
    }

    private static func listProviders() {
        switch ServerConfig.load() {
        case .success(let config):
            if config.providers.isEmpty {
                print("No providers configured.")
                print("Add one: llmserverplus provider add openai https://api.openai.com/v1 sk-...")
                return
            }
            print("Configured providers:")
            for p in config.providers {
                let hasKey = ProviderKeychain.exists(for: p.name)
                let status = p.enabled ? (hasKey ? "ready" : "no key") : "disabled"
                print("  \(p.name) — \(p.baseURL) [\(status)]")
            }
        case .failure(let error):
            print("Error loading config: \(error)")
        }
    }

    private static func addProvider(name: String, url: String, key: String) {
        guard !key.isEmpty else {
            print("Error: API key is required. Usage: llmserverplus provider add \(name) <url> <key>")
            return
        }

        var config: ServerConfig
        switch ServerConfig.load() {
        case .success(let c): config = c
        case .failure: config = ServerConfig()
        }

        let providerConfig = RemoteProviderConfig.custom(name: name, baseURL: url, apiKey: key)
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

    private static func removeProvider(name: String) {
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

    private static func testProvider(name: String) async {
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

        guard let apiKey = try? ProviderKeychain.retrieve(for: name) else {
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
}
