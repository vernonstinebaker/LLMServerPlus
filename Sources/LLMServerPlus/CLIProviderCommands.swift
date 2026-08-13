import Foundation
import LLMServerModels
import Providers

extension CLICommandRunner {
    static func listProviders() {
        switch ServerConfig.load() {
        case let .success(config):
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
        case let .failure(error):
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
        case let .success(c): config = c
        case let .failure(error):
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
        let provider = ProviderRegistry.make(config: providerConfig, apiKey: apiKey)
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
