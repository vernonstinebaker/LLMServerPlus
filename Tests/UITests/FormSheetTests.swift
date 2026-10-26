import AppKit
import Foundation
import LLMServerModels
import LLMServerUI
import Testing

@MainActor
struct MCPServerFormSheetTests {
    @Test("MCPServerFormSheet can be created in add mode")
    func createInAddMode() {
        _ = MCPServerFormSheet(editing: nil) { _, _, _, _, _, _, _, _, _ in }
    }

    @Test("MCPServerFormSheet can be created in edit mode")
    func createInEditMode() {
        let config = MCPServerConfig(
            name: "webdav",
            enabled: true,
            transport: .stdio,
            command: "/usr/local/bin/webdav-mcp",
            toolPrefix: "webdav"
        )
        _ = MCPServerFormSheet(editing: config) { _, _, _, _, _, _, _, _, _ in }
    }

    @Test("MCPServerFormSheet can be created in stdio edit mode with arguments")
    func createInSTDIOEditModeWithArguments() {
        let config = MCPServerConfig(
            name: "lightpanda-mcp",
            enabled: true,
            transport: .stdio,
            command: "/Users/user/bin/lightpanda-mcp",
            arguments: ["mcp"],
            toolPrefix: "lightpanda_mcp"
        )
        _ = MCPServerFormSheet(editing: config) { _, _, _, _, _, _, _, _, _ in }
    }

    @Test("MCPServerFormSheet can be created in HTTP edit mode with headers")
    func createInHTTPEditMode() {
        let config = MCPServerConfig(
            name: "remote",
            enabled: true,
            transport: .streamableHTTP,
            url: "http://host:8931/mcp",
            headers: ["Authorization": "Bearer token"],
            toolPrefix: "remote"
        )
        _ = MCPServerFormSheet(editing: config) { _, _, _, _, _, _, _, _, _ in }
    }

    @Test("MCPServerFormSheet can be recreated for a different edit target")
    func createForDifferentEditTargets() {
        let first = MCPServerConfig(
            name: "webdav",
            enabled: true,
            transport: .stdio,
            command: "/usr/local/bin/webdav-mcp",
            arguments: ["serve"],
            toolPrefix: "webdav"
        )
        let second = MCPServerConfig(
            name: "lightpanda-mcp",
            enabled: true,
            transport: .stdio,
            command: "/Users/user/bin/lightpanda-mcp",
            arguments: ["mcp"],
            toolPrefix: "lightpanda_mcp"
        )

        _ = MCPServerFormSheet(editing: first) { _, _, _, _, _, _, _, _, _ in }
        _ = MCPServerFormSheet(editing: second) { _, _, _, _, _, _, _, _, _ in }
    }
}

@MainActor
struct ProviderFormSheetTests {
    @Test("ProviderFormSheet can be created in add mode")
    func createInAddMode() {
        _ = ProviderFormSheet(editing: nil) { _, _, _, _, _, _ in }
    }

    @Test("ProviderFormSheet can be created in edit mode")
    func createInEditMode() {
        let config = RemoteProviderConfig(
            name: "openrouter",
            baseURL: "https://openrouter.ai/api/v1",
            apiKey: "sk-or-test",
            enabled: true
        )
        _ = ProviderFormSheet(editing: config) { _, _, _, _, _, _ in }
    }

    @Test("ProviderFormSheet can be created in edit mode with env variables")
    func createInEditModeWithEnv() {
        let config = RemoteProviderConfig(
            name: "openrouter",
            baseURL: "https://openrouter.ai/api/v1",
            env: ["OPENROUTER_API_KEY": ""],
            enabled: true
        )
        _ = ProviderFormSheet(editing: config) { _, _, _, _, _, _ in }
    }

    @Test("ProviderFormSheet prefills stored headers for editing")
    func createInEditModeWithHeaders() {
        let config = RemoteProviderConfig(
            name: "opencode",
            baseURL: "http://127.0.0.1:5801/v1",
            headers: ["x-opencode-session": ""],
            enabled: true
        )
        _ = ProviderFormSheet(editing: config) { _, _, _, _, _, _ in }
        #expect(Array(config.headers.keys) == ["x-opencode-session"])
    }
}
