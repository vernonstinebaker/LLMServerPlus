import Foundation
import LLMServerCLI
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
        #expect(command == .providerAdd(name: "openai", url: "https://api.openai.com/v1", key: "sk-test"))
    }

    @Test("parse provider commands")
    func parseProviderCommands() {
        #expect(CLI.parse(["llmserverplus", "providers"]) == .providers)
        #expect(CLI.parse(["llmserverplus", "provider", "remove", "openai"]) == .providerRemove(name: "openai"))
        #expect(CLI.parse(["llmserverplus", "provider", "test", "gemini"]) == .providerTest(name: "gemini"))
    }

    @Test("parse MCP commands")
    func parseMCPCommands() {
        #expect(CLI.parse(["llmserverplus", "mcp", "servers"]) == .mcpServers)
        #expect(
            CLI.parse([
                "llmserverplus", "mcp", "add-stdio", "webdav", "~/bin/webdav-mcp",
                "--arg", "--verbose",
                "--env", "WEBDAV_URL=https://dav.example.test/dav",
                "--env", "WEBDAV_USERNAME=bot"
            ]) == .mcpAddStdio(
                name: "webdav",
                command: "~/bin/webdav-mcp",
                args: ["--verbose"],
                env: ["WEBDAV_URL": "https://dav.example.test/dav", "WEBDAV_USERNAME": "bot"]
            )
        )
        #expect(
            CLI.parse([
                "llmserverplus", "mcp", "add-http", "playwright", "http://vdsmini:8931/mcp",
                "--header", "Authorization: Bearer token"
            ]) == .mcpAddHTTP(
                name: "playwright",
                url: "http://vdsmini:8931/mcp",
                headers: ["Authorization": "Bearer token"]
            )
        )
        #expect(CLI.parse(["llmserverplus", "mcp", "remove", "webdav"]) == .mcpRemove(name: "webdav"))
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
        let config = ServerConfig(port: 18080, modelsDirectory: "/tmp/models", listenHost: "0.0.0.0")
        #expect(ServerLaunchCommandBuilder.arguments(for: config) == [
            "serve",
            "--port",
            "18080",
            "--models-dir",
            "/tmp/models",
            "--expose"
        ])
    }

    @Test("server launch command builder omits --expose for localhost")
    func serverLaunchCommandBuilderLocalhostNoExpose() {
        let config = ServerConfig(port: 5801, modelsDirectory: "/tmp/models", listenHost: "127.0.0.1")
        let args = ServerLaunchCommandBuilder.arguments(for: config)
        #expect(args == ["serve", "--port", "5801", "--models-dir", "/tmp/models"])
        #expect(!args.contains("--expose"))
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

    @Test("DetachedServerController.stopRunningServer completes without error when offline")
    func detachedServerControllerStopOffline() async {
        await DetachedServerController.stopRunningServer(host: "127.0.0.1", port: 59996)
    }

    @Test("parse stress command options")
    func parseStressCommandOptions() {
        let command = CLI.parse([
            "llmserverplus", "stress",
            "--models-dir", "/Volumes/EnvoyUltra/models",
            "--cooldown", "3.5",
            "mlx-community/Qwen3.5-27B-8bit",
            "mlx-community/Qwen3.5-9B-MLX-4bit"
        ])

        #expect(command == .stress(
            modelsDir: "/Volumes/EnvoyUltra/models",
            models: ["mlx-community/Qwen3.5-27B-8bit", "mlx-community/Qwen3.5-9B-MLX-4bit"],
            cooldownSeconds: 3.5
        ))
    }

    @Test("server process state running check reflects saved pid")
    func serverProcessStateRunningCheckReflectsSavedPid() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let state = ServerProcessState(
            pid: getpid(),
            host: "127.0.0.1",
            port: ServerConfig.defaultPort,
            modelsDirectory: "/tmp/models"
        )
        try state.save(to: path)
        defer { try? ServerProcessState.remove(at: path) }

        let loaded = try ServerProcessState.load(from: path).get()
        #expect(loaded.pid == getpid())
        #expect(ServerProcessState.isProcessRunning(loaded.pid))
    }

    @Test("detached server controller reports running state from current pid")
    func detachedControllerReportsRunningState() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let state = ServerProcessState(
            pid: getpid(),
            host: "127.0.0.1",
            port: ServerConfig.defaultPort,
            modelsDirectory: "/tmp/models"
        )
        try state.save(to: path)
        defer { try? ServerProcessState.remove(at: path) }

        let loaded = try ServerProcessState.load(from: path).get()
        #expect(ServerProcessState.isProcessRunning(loaded.pid))
    }
}
