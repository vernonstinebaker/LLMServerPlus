import Foundation

public enum CLI {
    public enum ProviderCommand: Equatable, Sendable {
        case list
        case add(name: String, url: String, key: String)
        case remove(name: String)
        case test(name: String)
    }

    public enum MCPCommand: Equatable, Sendable {
        case list
        case addStdio(name: String, command: String, args: [String], env: [String: String])
        case addHTTP(name: String, url: String, headers: [String: String])
        case remove(name: String)
        case bridge
    }

    public enum Command: Equatable, Sendable {
        // swiftlint:disable:next enum_case_associated_values_count
        case serve(
            port: Int?,
            modelsDir: String?,
            expose: Bool,
            maxConcurrentSlots: Int?,
            maxQueueDepth: Int?,
            wiredLimitMB: Int?
        )
        case list(modelsDir: String?, validate: Bool)
        case stress(modelsDir: String?, models: [String], cooldownSeconds: Double)
        case provider(ProviderCommand)
        case mcp(MCPCommand)
        case status
        case stop
        case reload
        case help
    }

    private static let commandParsers: [String: @Sendable ([String]) -> Command] = [
        "serve": parseServe,
        "list": parseList,
        "stress": parseStress,
        "providers": { _ in .provider(.list) },
        "provider": parseProvider,
        "status": { _ in .status },
        "mcp": parseMCP,
        "stop": { _ in .stop },
        "reload": { _ in .reload },
        "mcp-bridge": { _ in .mcp(.bridge) },
        "help": { _ in .help },
        "--help": { _ in .help },
        "-h": { _ in .help }
    ]

    public static func parse(_ arguments: [String]) -> Command {
        guard arguments.count > 1, let parser = commandParsers[arguments[1]] else {
            return .help
        }
        return parser(arguments)
    }
}

private extension CLI {
    static func parseServe(_ arguments: [String]) -> Command {
        var port: Int?
        var modelsDir: String?
        var expose = false
        var maxConcurrentSlots: Int?
        var maxQueueDepth: Int?
        var wiredLimitMB: Int?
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
            case "--max-concurrent-slots" where i + 1 < arguments.count:
                maxConcurrentSlots = Int(arguments[i + 1])
                i += 2
            case "--max-queue-depth" where i + 1 < arguments.count:
                maxQueueDepth = Int(arguments[i + 1])
                i += 2
            case "--wired-limit" where i + 1 < arguments.count:
                wiredLimitMB = Int(arguments[i + 1])
                i += 2
            default:
                i += 1
            }
        }
        return .serve(
            port: port,
            modelsDir: modelsDir,
            expose: expose,
            maxConcurrentSlots: maxConcurrentSlots,
            maxQueueDepth: maxQueueDepth,
            wiredLimitMB: wiredLimitMB
        )
    }

    static func parseList(_ arguments: [String]) -> Command {
        var modelsDir: String?
        var validate = false
        var index = 2
        while index < arguments.count {
            switch arguments[index] {
            case "--models-dir" where index + 1 < arguments.count:
                modelsDir = arguments[index + 1]
                index += 2
            case "--validate":
                validate = true
                index += 1
            default:
                index += 1
            }
        }
        return .list(modelsDir: modelsDir, validate: validate)
    }

    static func parseStress(_ arguments: [String]) -> Command {
        var modelsDir: String?
        var cooldownSeconds = 2.0
        var models: [String] = []
        var index = 2
        while index < arguments.count {
            switch arguments[index] {
            case "--models-dir" where index + 1 < arguments.count:
                modelsDir = arguments[index + 1]
                index += 2
            case "--cooldown" where index + 1 < arguments.count:
                cooldownSeconds = Double(arguments[index + 1]) ?? cooldownSeconds
                index += 2
            default:
                models.append(arguments[index])
                index += 1
            }
        }
        return .stress(modelsDir: modelsDir, models: models, cooldownSeconds: cooldownSeconds)
    }

    static func parseProvider(_ arguments: [String]) -> Command {
        guard arguments.count > 2 else { return .help }
        switch arguments[2] {
        case "add":
            guard arguments.count >= 5 else { return .help }
            let name = arguments[3]
            if arguments.count >= 7, arguments[4] == "--url" {
                let url = arguments[5]
                let key = arguments.count >= 8 && arguments[6] == "--key" ? arguments[7] : ""
                return .provider(.add(name: name, url: url, key: key))
            }
            let positionalKey = arguments.count > 5 && !arguments[5].hasPrefix("--") ? arguments[5] : ""
            return .provider(.add(name: name, url: arguments[4], key: positionalKey))
        case "remove":
            guard arguments.count >= 4 else { return .help }
            return .provider(.remove(name: arguments[3]))
        case "test":
            guard arguments.count >= 4 else { return .help }
            return .provider(.test(name: arguments[3]))
        default:
            return .help
        }
    }

    static func parseMCP(_ arguments: [String]) -> Command {
        guard arguments.count > 2 else { return .help }
        switch arguments[2] {
        case "servers":
            return .mcp(.list)
        case "remove":
            guard arguments.count >= 4 else { return .help }
            return .mcp(.remove(name: arguments[3]))
        case "add-stdio":
            return parseMCPAddStdio(arguments)
        case "add-http":
            return parseMCPAddHTTP(arguments)
        default:
            return .help
        }
    }

    static func parseMCPAddStdio(_ arguments: [String]) -> Command {
        guard arguments.count >= 5 else { return .help }
        let name = arguments[3]
        let command = arguments[4]
        var args: [String] = []
        var env: [String: String] = [:]
        var index = 5
        while index < arguments.count {
            switch arguments[index] {
            case "--arg" where index + 1 < arguments.count:
                args.append(arguments[index + 1])
                index += 2
            case "--env" where index + 1 < arguments.count:
                let pair = arguments[index + 1].split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2 {
                    env[pair[0]] = pair[1]
                }
                index += 2
            default:
                index += 1
            }
        }
        return .mcp(.addStdio(name: name, command: command, args: args, env: env))
    }

    static func parseMCPAddHTTP(_ arguments: [String]) -> Command {
        guard arguments.count >= 5 else { return .help }
        let name = arguments[3]
        let url = arguments[4]
        var headers: [String: String] = [:]
        var index = 5
        while index < arguments.count {
            if arguments[index] == "--header", index + 1 < arguments.count {
                let pair = arguments[index + 1].split(separator: ":", maxSplits: 1).map(String.init)
                if pair.count == 2 {
                    headers[pair[0]] = pair[1].trimmingCharacters(in: .whitespaces)
                }
                index += 2
            } else {
                index += 1
            }
        }
        return .mcp(.addHTTP(name: name, url: url, headers: headers))
    }
}

public extension CLI {
    static let helpText = """
    LLMServerPlus — Local LLM server and remote provider proxy

    Usage:
      llmserverplus <command> [options]

    Commands:
      serve                   Start the server
      list                    List available local models
      stress                  Run sequential local-model inference stress checks
      providers               List configured remote providers
      provider add            Add a remote provider
      provider remove         Remove a remote provider
      provider test           Test a provider connection
      mcp servers             List configured MCP servers
      mcp add-stdio          Add a stdio MCP server
      mcp add-http           Add a streamable HTTP MCP server
      mcp remove             Remove a configured MCP server
      status                  Check server status
      stop                    Stop the running server
      reload                  Reload config in the running server (SIGHUP)
      mcp-bridge              Stdio bridge to the local daemon's MCP endpoints
      help                    Show this help

    Serve Options:
      --port <port>                  Server port (default: 5801)
      --models-dir <path>            Models directory (default: ~/MLXModels)
      --expose                       Allow LAN connections
      --max-concurrent-slots <n>     Max concurrent inference slots (default: from config)
      --max-queue-depth <n>          Max queued requests (default: from config)
      --wired-limit <MB>              Set wired memory limit in MB (macOS 26+)

    Stress Options:
      --models-dir <path>    Models directory override
      --cooldown <seconds>   Delay between model runs (default: 2.0)

    Provider Examples:
      llmserverplus provider add openai https://api.openai.com/v1 sk-...
      llmserverplus provider add gemini https://generativelanguage.googleapis.com/v1beta AIza...
      llmserverplus provider add custom-name https://my-proxy.com/v1 my-key
      llmserverplus providers
      llmserverplus provider test openai
      llmserverplus provider remove openai
      llmserverplus mcp add-stdio webdav ~/bin/webdav-mcp --env WEBDAV_URL=http://your-webdav.example:8080/remote.php/dav/files/user --env WEBDAV_USERNAME=your-username --env WEBDAV_PASSWORD=your-password
      llmserverplus mcp add-http playwright http://localhost:8931/mcp
      llmserverplus mcp servers

    Model Access:
      Local:    Use model name directly (e.g., mlx-community/Qwen3.6-27B-4bit)
      Remote:   Use provider/model format (e.g., openai/gpt-4o, gemini/gemini-2.0-flash)
    """
}
