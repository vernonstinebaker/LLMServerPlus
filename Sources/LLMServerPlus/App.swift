import Foundation
import LLMServerModels
import Inference

@main
struct Main {
    static func main() async {
        let command = CLI.parse(CommandLine.arguments)

        switch command {
        case .help:
            print(CLI.helpText)

        case .serve(let port, let modelsDir, _):
            var config = ServerConfig.load()
            if let port = port { config.port = port }
            if let dir = modelsDir { config.modelsDirectory = dir }
            print("Starting LLMServerPlus on port \(config.port)")
            print("Models directory: \(config.modelsDirectory)")
            do {
                try config.save()
            } catch {
                print("Warning: Could not save config: \(error)")
            }
            // TODO: Start server (Phase 2)
            print("Server not yet implemented (Phase 2)")

        case .list(let modelsDir):
            var config = ServerConfig.load()
            if let dir = modelsDir { config.modelsDirectory = dir }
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
}
