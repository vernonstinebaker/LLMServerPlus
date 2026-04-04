import Foundation
import LLMServerModels
import Testing

struct MCPServerConfigTests {
    @Test("minimal JSON with only required fields decodes without crashing")
    func minimalJSONDecodes() throws {
        let json = Data("""
        {"name":"webdav","transport":"stdio","command":"/usr/bin/npx"}
        """.utf8)

        let config = try JSONCoding.decode(MCPServerConfig.self, from: json)
        #expect(config.name == "webdav")
        #expect(config.transport == .stdio)
        #expect(config.command == "/usr/bin/npx")
        #expect(config.enabled == true)
        #expect(config.arguments.isEmpty)
        #expect(config.environment.isEmpty)
        #expect(config.headers.isEmpty)
        #expect(config.autoConnect == true)
        #expect(config.toolCallTimeoutSeconds == 45)
    }

    @Test("toolPrefix defaults to sanitized name when absent from JSON")
    func toolPrefixDefaultsToSanitizedName() throws {
        let json = Data("""
        {"name":"webdav-mcp","transport":"stdio","command":"/usr/bin/npx"}
        """.utf8)

        let config = try JSONCoding.decode(MCPServerConfig.self, from: json)
        #expect(config.toolPrefix == "webdav_mcp")
    }

    @Test("array of MCPServerConfig decodes even when individual entries lack optional fields")
    func arrayDecodesWithMissingFields() throws {
        let json = Data("""
        [
          {"name":"server-a","transport":"stdio","command":"/bin/a"},
          {"name":"server-b","transport":"streamable_http","url":"http://host/mcp"}
        ]
        """.utf8)

        let configs = try JSONCoding.decode([MCPServerConfig].self, from: json)
        #expect(configs.count == 2)
        #expect(configs[0].name == "server-a")
        #expect(configs[1].name == "server-b")
    }

    @Test("explicit values are preserved when present in JSON")
    func explicitValuesPreserved() throws {
        let json = Data("""
        {
          "name":"playwright","transport":"streamable_http",
          "url":"http://host:9000/mcp",
          "enabled":false,
          "headers":{"Authorization":"Bearer tok"},
          "environment":{"FOO":"bar"},
          "autoConnect":false,
          "toolPrefix":"pw",
          "toolCallTimeoutSeconds":90,
          "arguments":["--flag"]
        }
        """.utf8)

        let config = try JSONCoding.decode(MCPServerConfig.self, from: json)
        #expect(config.enabled == false)
        #expect(config.headers["Authorization"] == "Bearer tok")
        #expect(config.environment["FOO"] == "bar")
        #expect(config.autoConnect == false)
        #expect(config.toolPrefix == "pw")
        #expect(config.toolCallTimeoutSeconds == 90)
        #expect(config.arguments == ["--flag"])
    }
}
