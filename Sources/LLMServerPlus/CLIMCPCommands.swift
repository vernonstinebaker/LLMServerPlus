import Foundation
import LLMServerModels

extension CLICommandRunner {
    static func listMCPServers() {
        let config = (try? ServerConfig.load().get()) ?? ServerConfig()
        if config.mcpServers.isEmpty {
            print("No MCP servers configured.")
            return
        }
        print("Configured MCP servers:")
        for server in config.mcpServers {
            switch server.transport {
            case .stdio:
                print("  \(server.name) [stdio] \(server.command ?? "<missing-command>")")
            case .streamableHTTP:
                print("  \(server.name) [http] \(server.url ?? "<missing-url>")")
            }
        }
    }

    static func addMCPStdioServer(name: String, command: String, args: [String], env: [String: String]) {
        var config = (try? ServerConfig.load().get()) ?? ServerConfig()
        var servers = config.mcpServers.filter { $0.name != name }
        let expandedCommand = (command as NSString).expandingTildeInPath
        servers.append(MCPServerConfig(
            name: name,
            transport: .stdio,
            command: expandedCommand,
            arguments: args,
            environment: env
        ))
        config = config.with(mcpEnabled: true, mcpServers: servers)
        do {
            try config.save()
            print("Added MCP stdio server '\(name)'.")
        } catch {
            print("Error saving MCP config: \(error)")
        }
    }

    static func addMCPHTTPServer(name: String, url: String, headers: [String: String]) {
        var config = (try? ServerConfig.load().get()) ?? ServerConfig()
        var servers = config.mcpServers.filter { $0.name != name }
        servers.append(MCPServerConfig(name: name, transport: .streamableHTTP, url: url, headers: headers))
        config = config.with(mcpEnabled: true, mcpServers: servers)
        do {
            try config.save()
            print("Added MCP HTTP server '\(name)'.")
        } catch {
            print("Error saving MCP config: \(error)")
        }
    }

    static func removeMCPServer(name: String) {
        var config = (try? ServerConfig.load().get()) ?? ServerConfig()
        let oldCount = config.mcpServers.count
        config = config.with(mcpServers: config.mcpServers.filter { $0.name != name })
        if config.mcpServers.count == oldCount {
            print("MCP server '\(name)' not found.")
            return
        }
        if config.mcpServers.isEmpty {
            config = config.with(mcpEnabled: false)
        }
        do {
            try config.save()
            print("Removed MCP server '\(name)'.")
        } catch {
            print("Error saving MCP config: \(error)")
        }
    }
}
