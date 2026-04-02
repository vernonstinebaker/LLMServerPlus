import Foundation
import Inference
import LLMServerModels

extension CLICommandRunner {
    static func runStress(models: [String], config: ServerConfig, cooldownSeconds: Double) async {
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
}
