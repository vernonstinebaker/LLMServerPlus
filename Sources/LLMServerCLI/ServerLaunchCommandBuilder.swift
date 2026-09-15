import Foundation
import LLMServerModels

public enum ServerLaunchCommandBuilder {
    public static func arguments(for config: ServerConfig) -> [String] {
        var arguments = [
            "serve",
            "--port", String(config.port),
            "--models-dir", config.modelsDirectory,
            "--max-concurrent-slots", String(config.maxConcurrentInferenceSlots),
            "--max-queue-depth", String(config.maxInferenceQueueDepth)
        ]
        if let wiredLimitMB = config.localWiredLimitMB {
            arguments += ["--wired-limit", String(wiredLimitMB)]
        }
        if config.listenHost != "127.0.0.1" {
            arguments.append("--expose")
        }
        return arguments
    }
}
