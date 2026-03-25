import Foundation
import LLMServerModels
import Inference

@main
enum Entry {
    static func main() async {
        let command = CLI.parse(CommandLine.arguments)

        switch command {
        case .help:
            print(CLI.helpText)

        case .serve(let port, let modelsDir, _):
            let config = loadConfig(port: port, modelsDir: modelsDir)
            print("Starting LLMServerPlus on port \(config.port)")
            print("Models directory: \(config.modelsDirectory)")
            print("Server not yet implemented (Phase 2)")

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

        case .status:
            print("Status: not yet implemented")

        case .stop:
            print("Stop: not yet implemented")
        }
    }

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
}
