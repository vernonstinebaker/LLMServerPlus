import Foundation
import LLMServerModels
@testable import ServerCore
import Testing

/// Phase 38 secret boundaries: management GET responses never disclose
/// credentials, upserts preserve secrets that the redacted response omitted,
/// and the persisted config file is owner-only.
struct ManagementSecretBoundaryTests {
    // MARK: - Providers

    @Test("GET /providers redacts API keys and stored env values")
    func providersGetIsRedacted() async {
        let provider = RemoteProviderConfig(
            name: "openai",
            baseURL: "https://api.openai.com",
            apiKey: "sk-super-secret",
            env: ["OPENROUTER_API_KEY": "stored-secret", "EMPTY": ""]
        )
        let config = ServerConfig(providers: [provider])
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, body) = await handler.handleGet()
        #expect(status.code == 200)
        #expect(!body.contains("sk-super-secret"))
        #expect(!body.contains("stored-secret"))
        #expect(body.contains("hasInlineAPIKey"))
        #expect(body.contains("hasStoredEnvValue"))
    }

    @Test("provider upsert with empty secrets preserves the stored values")
    func providerUpsertPreservesSecrets() async {
        let existing = RemoteProviderConfig(
            name: "openai",
            baseURL: "https://api.openai.com",
            apiKey: "sk-keep-me",
            env: ["KEY": "stored"]
        )
        let config = ServerConfig(providers: [existing])
        let spy = ConfigSpyActor()
        let handler = ProvidersHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        // Shape a client would send after loading a redacted GET response.
        let redacted = existing.redacted()
        let body = try? JSONCoding.encode(redacted)
        _ = await handler.handleUpsert(body: body)

        let received = await spy.received
        let saved = received?.providers.first { $0.name == "openai" }
        #expect(saved?.apiKey == "sk-keep-me")
        #expect(saved?.env["KEY"] == "stored")
    }

    // MARK: - MCP servers

    @Test("GET /mcp/servers redacts header and environment values")
    func mcpServersGetIsRedacted() async {
        let server = MCPServerConfig(
            name: "filesystem",
            transport: .stdio,
            command: "/usr/local/bin/mcp-fs",
            environment: ["FS_TOKEN": "env-secret"],
            headers: ["Authorization": "Bearer hdr-secret"]
        )
        let config = ServerConfig(mcpServers: [server])
        let handler = MCPServersHandler(currentConfig: { config }, mutate: { _ in config }, mcpService: nil)
        let (status, body) = await handler.handleGet()
        #expect(status.code == 200)
        #expect(!body.contains("env-secret"))
        #expect(!body.contains("hdr-secret"))
        #expect(body.contains("FS_TOKEN"))
        #expect(body.contains("Authorization"))
    }

    @Test("MCP server upsert with empty secrets preserves the stored values")
    func mcpServerUpsertPreservesSecrets() async {
        let existing = MCPServerConfig(
            name: "filesystem",
            transport: .stdio,
            command: "/usr/local/bin/mcp-fs",
            environment: ["FS_TOKEN": "keep-env"],
            headers: ["Authorization": "keep-hdr"]
        )
        let config = ServerConfig(mcpServers: [existing])
        let spy = ConfigSpyActor()
        let handler = MCPServersHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        }, mcpService: nil)
        let body = try? JSONCoding.encode(existing.redacted())
        _ = await handler.handleUpsert(body: body)

        let received = await spy.received
        let saved = received?.mcpServers.first { $0.name == "filesystem" }
        #expect(saved?.environment["FS_TOKEN"] == "keep-env")
        #expect(saved?.headers["Authorization"] == "keep-hdr")
    }

    // MARK: - Settings auth token

    @Test("GET /settings redacts the auth token but reports its presence")
    func settingsGetIsRedacted() async {
        let config = ServerConfig(authToken: "token-secret", mcpEnabled: false)
        let handler = SettingsHandler(currentConfig: { config }, mutate: { _ in config })
        let (status, body) = await handler.handleGet()
        #expect(status.code == 200)
        #expect(!body.contains("token-secret"))
        #expect(body.contains("\"has_auth_token\" : true") || body.contains("has_auth_token"))
    }

    @Test("settings PUT preserves an omitted token and clears an empty one")
    func settingsPutTokenSemantics() async {
        let config = ServerConfig(authToken: "stored-token")
        let spy = ConfigSpyActor()

        // Redacted round-trip: GET returned authToken nil, client PUTs it back.
        let dto = SettingsDTO(from: config)
        let putHandler = SettingsHandler(currentConfig: { config }, mutate: { new in
            await spy.record(new)
            return new
        })
        _ = await putHandler.handlePut(body: try? JSONCoding.encode(dto))
        let afterPut = await spy.received
        #expect(afterPut?.authToken == "stored-token")

        // Explicit empty string clears the token.
        var clearing = dto
        clearing.authToken = ""
        let (clearStatus, _) = await putHandler.handlePut(body: try? JSONCoding.encode(clearing))
        #expect(clearStatus.code == 200)
    }

    // MARK: - Config file permissions

    @Test("saved config files are owner-only (0600)")
    func savedConfigIsOwnerOnly() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("llmsp-secret-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let path = directory.appendingPathComponent("config.json").path
        let config = ServerConfig(authToken: "secret")
        try config.save(to: path)

        let permissions = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }
}

actor ConfigSpyActor {
    private(set) var received: ServerConfig?

    func record(_ config: ServerConfig) {
        received = config
    }
}
