import Foundation

public enum CLI {
    public enum Command: Equatable {
        case serve(port: Int?, modelsDir: String?, expose: Bool)
        case list(modelsDir: String?)
        case providers
        case providerAdd(name: String, url: String, key: String)
        case providerRemove(name: String)
        case providerTest(name: String)
        case status
        case stop
        case help
    }

    public static func parse(_ arguments: [String]) -> Command {
        guard arguments.count > 1 else { return .help }

        switch arguments[1] {
        case "serve":
            var port: Int?
            var modelsDir: String?
            var expose = false
            var i = 2
            while i < arguments.count {
                switch arguments[i] {
                case "--port" where i + 1 < arguments.count:
                    port = Int(arguments[i + 1])
                    i += 2
                case "--models-dir" where i + 1 < arguments.count:
                    modelsDir = arguments[i + 1]
                    i += 2
                case "--expose":
                    expose = true
                    i += 1
                default:
                    i += 1
                }
            }
            return .serve(port: port, modelsDir: modelsDir, expose: expose)

        case "list":
            var modelsDir: String?
            if let idx = arguments.firstIndex(of: "--models-dir"), idx + 1 < arguments.count {
                modelsDir = arguments[idx + 1]
            }
            return .list(modelsDir: modelsDir)

        case "providers":
            return .providers

        case "provider":
            guard arguments.count > 2 else { return .help }
            switch arguments[2] {
            case "add":
                guard arguments.count >= 5 else { return .help }
                let name = arguments[3]
                if arguments.count >= 7, arguments[4] == "--url" {
                    // provider add <name> --url <url> --key <key>
                    let url = arguments[5]
                    let key = arguments.count >= 8 && arguments[6] == "--key" ? arguments[7] : ""
                    return .providerAdd(name: name, url: url, key: key)
                }
                // provider add <name> <url> <key>
                return .providerAdd(name: name, url: arguments[4], key: arguments.count > 5 ? arguments[5] : "")

            case "remove":
                guard arguments.count >= 4 else { return .help }
                return .providerRemove(name: arguments[3])

            case "test":
                guard arguments.count >= 4 else { return .help }
                return .providerTest(name: arguments[3])

            default:
                return .help
            }

        case "status":
            return .status

        case "stop":
            return .stop

        case "help", "--help", "-h":
            return .help

        default:
            return .help
        }
    }

    public static let helpText = """
    LLMServerPlus — Local LLM server and remote provider proxy

    Usage:
      llmserverplus <command> [options]

    Commands:
      serve                   Start the server
      list                    List available local models
      providers               List configured remote providers
      provider add            Add a remote provider
      provider remove         Remove a remote provider
      provider test           Test a provider connection
      status                  Check server status
      stop                    Stop the running server
      help                    Show this help

    Serve Options:
      --port <port>          Server port (default: 11434)
      --models-dir <path>    Models directory (default: ~/MLXModels)
      --expose               Allow LAN connections

    Provider Examples:
      llmserverplus provider add openai https://api.openai/v1 sk-...
      llmserverplus provider add gemini https://generativelanguage.googleapis.com/v1beta AIza...
      llmserverplus provider add custom-name https://my-proxy.com/v1 my-key
      llmserverplus providers
      llmserverplus provider test openai
      llmserverplus provider remove openai

    Model Access:
      Local:    Use model name directly (e.g., mlx-community/Qwen3.5-9B-MLX-4bit)
      Remote:   Use provider/model format (e.g., openai/gpt-4o, gemini/gemini-2.0-flash)
    """
}
