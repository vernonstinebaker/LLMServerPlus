import Foundation
@testable import LLMServerCLI
import LLMServerModels
import Testing

struct CLITests {
    @Test("parse serve options")
    func parseServeOptions() {
        let command = CLI.parse(["llmserverplus", "serve", "--port", "8080", "--models-dir", "/tmp/models", "--expose"])
        #expect(command == .serve(
            port: 8080,
            modelsDir: "/tmp/models",
            expose: true,
            maxConcurrentSlots: nil,
            maxQueueDepth: nil,
            wiredLimitMB: nil
        ))
    }

    @Test("serve --max-concurrent-slots sets associated value")
    func serveFlagMaxConcurrentSlots() {
        let cmd = CLI.parse(["llmserverplus", "serve", "--max-concurrent-slots", "4"])
        guard case let .serve(_, _, _, slots, _, _) = cmd else {
            Issue.record("Expected .serve command")
            return
        }
        #expect(slots == 4)
    }

    @Test("serve --max-queue-depth sets associated value")
    func serveFlagMaxQueueDepth() {
        let cmd = CLI.parse(["llmserverplus", "serve", "--max-queue-depth", "20"])
        guard case let .serve(_, _, _, _, depth, _) = cmd else {
            Issue.record("Expected .serve command")
            return
        }
        #expect(depth == 20)
    }

    @Test("serve without concurrency flags defaults to nil")
    func serveFlagConcurrencyDefaults() {
        guard case let .serve(_, _, _, slots, depth, _) = CLI.parse(["llmserverplus", "serve"]) else {
            Issue.record("Expected .serve command")
            return
        }
        #expect(slots == nil && depth == nil)
    }

    @Test("serve --wired-limit sets associated value")
    func serveFlagWiredLimit() {
        let cmd = CLI.parse(["llmserverplus", "serve", "--wired-limit", "8192"])
        guard case let .serve(_, _, _, _, _, wiredLimitMB) = cmd else {
            Issue.record("Expected .serve command")
            return
        }
        #expect(wiredLimitMB == 8192)
    }

    @Test("parse provider add long form")
    func parseProviderAddLongForm() {
        let command = CLI.parse([
            "llmserverplus",
            "provider",
            "add",
            "openai",
            "--url",
            "https://api.openai.com/v1",
            "--key",
            "sk-test"
        ])
        #expect(command == .provider(.add(name: "openai", url: "https://api.openai.com/v1", key: "sk-test")))
    }

    @Test("parse provider commands")
    func parseProviderCommands() {
        #expect(CLI.parse(["llmserverplus", "providers"]) == .provider(.list))
        #expect(CLI.parse(["llmserverplus", "provider", "remove", "openai"]) == .provider(.remove(name: "openai")))
        #expect(CLI.parse(["llmserverplus", "provider", "test", "gemini"]) == .provider(.test(name: "gemini")))
    }

    @Test("parse MCP commands")
    func parseMCPCommands() {
        #expect(CLI.parse(["llmserverplus", "mcp", "servers"]) == .mcp(.list))
        #expect(
            CLI.parse([
                "llmserverplus", "mcp", "add-stdio", "webdav", "~/bin/webdav-mcp",
                "--arg", "--verbose",
                "--env", "WEBDAV_URL=https://dav.example.test/dav",
                "--env", "WEBDAV_USERNAME=bot"
            ]) == .mcp(.addStdio(
                name: "webdav",
                command: "~/bin/webdav-mcp",
                args: ["--verbose"],
                env: ["WEBDAV_URL": "https://dav.example.test/dav", "WEBDAV_USERNAME": "bot"]
            ))
        )
        #expect(
            CLI.parse([
                "llmserverplus", "mcp", "add-http", "playwright", "http://localhost:8931/mcp",
                "--header", "Authorization: Bearer token"
            ]) == .mcp(.addHTTP(
                name: "playwright",
                url: "http://localhost:8931/mcp",
                headers: ["Authorization": "Bearer token"]
            ))
        )
        #expect(CLI.parse(["llmserverplus", "mcp", "remove", "webdav"]) == .mcp(.remove(name: "webdav")))
    }

    @Test("parse list --validate")
    func parseListValidate() {
        #expect(CLI.parse(["llmserverplus", "list", "--validate"]) == .list(modelsDir: nil, validate: true))
        #expect(
            CLI.parse(["llmserverplus", "list", "--models-dir", "/tmp/models", "--validate"])
                == .list(modelsDir: "/tmp/models", validate: true)
        )
        #expect(CLI.parse(["llmserverplus", "list"]) == .list(modelsDir: nil, validate: false))
    }

    @Test("parse reload command")
    func parseReloadCommand() {
        #expect(CLI.parse(["llmserverplus", "reload"]) == .reload)
    }

    @Test("unknown command falls back to help")
    func unknownCommandFallsBackToHelp() {
        #expect(CLI.parse(["llmserverplus", "bogus"]) == .help)
    }

    @Test("server launch command builder reflects config")
    func serverLaunchCommandBuilderReflectsConfig() {
        let config = ServerConfig(
            port: 18080,
            modelsDirectory: "/tmp/models",
            listenHost: "0.0.0.0",
            maxConcurrentInferenceSlots: 4,
            maxInferenceQueueDepth: 20,
            localWiredLimitMB: 8192
        )
        #expect(ServerLaunchCommandBuilder.arguments(for: config) == [
            "serve",
            "--port",
            "18080",
            "--models-dir",
            "/tmp/models",
            "--max-concurrent-slots",
            "4",
            "--max-queue-depth",
            "20",
            "--wired-limit",
            "8192",
            "--expose"
        ])
    }

    @Test("server launch command builder omits --expose for localhost")
    func serverLaunchCommandBuilderLocalhostNoExpose() {
        let config = ServerConfig(port: 5801, modelsDirectory: "/tmp/models", listenHost: "127.0.0.1")
        let args = ServerLaunchCommandBuilder.arguments(for: config)
        #expect(args == [
            "serve",
            "--port",
            "5801",
            "--models-dir",
            "/tmp/models",
            "--max-concurrent-slots",
            "1",
            "--max-queue-depth",
            "10"
        ])
        #expect(!args.contains("--expose"))
    }

    @Test("server launch command builder omits --expose for custom interface IP")
    func serverLaunchCommandBuilderCustomIPNoExpose() {
        let config = ServerConfig(port: 5801, modelsDirectory: "/tmp/models", listenHost: "192.168.1.10")
        let args = ServerLaunchCommandBuilder.arguments(for: config)
        #expect(!args.contains("--expose"))
    }

    @Test("MCP bridge request carries bearer token when configured")
    func mcpBridgeRequestAuthorization() throws {
        let body = Data("{}".utf8)
        let endpoint = try #require(URL(string: "http://127.0.0.1:5801/mcp"))
        let authed = MCPBridgeCommand.makeRequest(
            config: ServerConfig(authToken: "bridge-token"),
            endpoint: endpoint,
            body: body
        )
        #expect(authed.httpMethod == "POST")
        #expect(authed.value(forHTTPHeaderField: "Authorization") == "Bearer bridge-token")
        #expect(authed.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(authed.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(authed.httpBody == body)

        let unauthed = MCPBridgeCommand.makeRequest(config: ServerConfig(), endpoint: endpoint, body: body)
        #expect(unauthed.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("shutdown request includes configured bearer token")
    func authenticatedShutdownRequest() throws {
        let request = try #require(
            DetachedServerController.shutdownRequest(
                host: "127.0.0.1",
                port: 5802,
                authToken: "test-token"
            )
        )

        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "http://127.0.0.1:5802/v1/shutdown")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
    }

    @Test("shutdown request omits authorization when no token is configured")
    func unauthenticatedShutdownRequest() throws {
        let request = try #require(
            DetachedServerController.shutdownRequest(host: "127.0.0.1", port: 5802, authToken: nil)
        )

        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("server launch command builder uses custom port")
    func serverLaunchCommandBuilderCustomPort() {
        let config = ServerConfig(port: 9999, modelsDirectory: "/data/models")
        let args = ServerLaunchCommandBuilder.arguments(for: config)
        #expect(args[2] == "9999")
    }

    @Test("DetachedServerController.isHealthy returns false when server is offline")
    func detachedServerControllerIsHealthyOffline() async {
        let healthy = await DetachedServerController.isHealthy(host: "127.0.0.1", port: 59997)
        #expect(!healthy)
    }

    @Test("unexpected restart delay is bounded exponential backoff")
    func unexpectedRestartDelayIsBounded() {
        #expect(ServerAutoStart.unexpectedRestartDelay(attempt: 1) == .seconds(1))
        #expect(ServerAutoStart.unexpectedRestartDelay(attempt: 2) == .seconds(2))
        #expect(ServerAutoStart.unexpectedRestartDelay(attempt: 3) == .seconds(4))
        #expect(ServerAutoStart.unexpectedRestartDelay(attempt: 99) == .seconds(16))
    }

    @Test("parse stress command options")
    func parseStressCommandOptions() {
        let command = CLI.parse([
            "llmserverplus", "stress",
            "--models-dir", "/path/to/models",
            "--cooldown", "3.5",
            "mlx-community/Qwen3.6-27B-4bit",
            "mlx-community/gemma-4-12B-it-8bit"
        ])

        #expect(command == .stress(
            modelsDir: "/path/to/models",
            models: ["mlx-community/Qwen3.6-27B-4bit", "mlx-community/gemma-4-12B-it-8bit"],
            cooldownSeconds: 3.5
        ))
    }
}
