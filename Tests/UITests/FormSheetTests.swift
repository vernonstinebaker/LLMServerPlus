import AppKit
import Foundation
import Testing
import LLMServerModels
import LLMServerUI

@Suite("MCPServerFormSheet Tests")
@MainActor
struct MCPServerFormSheetTests {
    @Test("MCPServerFormSheet can be created in add mode")
    func createInAddMode() {
        let _ = MCPServerFormSheet(editing: nil) { _, _, _, _, _, _, _, _ in }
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
        let _ = MCPServerFormSheet(editing: config) { _, _, _, _, _, _, _, _ in }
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
        let _ = MCPServerFormSheet(editing: config) { _, _, _, _, _, _, _, _ in }
    }
}

@Suite("ProviderFormSheet Tests")
@MainActor
struct ProviderFormSheetTests {
    @Test("ProviderFormSheet can be created in add mode")
    func createInAddMode() {
        let _ = ProviderFormSheet(editing: nil) { _, _, _, _, _ in }
    }

    @Test("ProviderFormSheet can be created in edit mode")
    func createInEditMode() {
        let config = RemoteProviderConfig(
            name: "openrouter",
            baseURL: "https://openrouter.ai/api/v1",
            apiKey: "sk-or-test",
            enabled: true
        )
        let _ = ProviderFormSheet(editing: config) { _, _, _, _, _ in }
    }

    @Test("ProviderFormSheet can be created in edit mode with env variables")
    func createInEditModeWithEnv() {
        let config = RemoteProviderConfig(
            name: "openrouter",
            baseURL: "https://openrouter.ai/api/v1",
            env: ["OPENROUTER_API_KEY": ""],
            enabled: true
        )
        let _ = ProviderFormSheet(editing: config) { _, _, _, _, _ in }
    }
}
