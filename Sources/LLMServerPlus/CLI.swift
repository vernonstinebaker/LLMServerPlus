import Foundation

public struct CLI {
    public enum Command: Equatable {
        case serve(port: Int?, modelsDir: String?, expose: Bool)
        case list(modelsDir: String?)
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
      serve       Start the server
      list        List available local models
      status      Check server status
      stop        Stop the running server
      help        Show this help

    Serve Options:
      --port <port>          Server port (default: 11434)
      --models-dir <path>    Models directory (default: ~/MLXModels)
      --expose               Allow LAN connections

    Examples:
      llmserverplus serve
      llmserverplus serve --port 8080 --models-dir ~/my-models
      llmserverplus list
      llmserverplus list --models-dir ~/LMStudio/models
    """
}
