import Foundation
import LLMServerModels
import MCP

extension MCPServiceManager {
    func registeredTool(named name: String) async -> MCPRegisteredTool? {
        if toolsByName[name] == nil {
            await ensureAutoConnectedServersAreConnected()
        }

        if
            toolsByName[name] == nil,
            let server = inferredServer(forPrefixedToolName: name),
            let attempt = lifecycles[server.id]?.activeAttempt
        {
            _ = try? await attempt.task.value
        }

        if toolsByName[name] == nil {
            for lifecycle in lifecycles.values {
                if let attempt = lifecycle.activeAttempt {
                    _ = try? await attempt.task.value
                }
            }
        }

        if toolsByName[name] == nil {
            await refreshRegisteredToolsFromConnections()
        }

        if
            toolsByName[name] == nil,
            let server = inferredServer(forPrefixedToolName: name)
        {
            try? await connectIfNeeded(server)
            await refreshRegisteredToolsFromConnections()
        }

        return toolsByName[name]
    }

    func fallbackTool(named name: String) async -> MCPRegisteredTool? {
        guard let server = inferredServer(forPrefixedToolName: name) else {
            return nil
        }

        if let attempt = lifecycles[server.id]?.activeAttempt {
            _ = try? await attempt.task.value
        }

        if lifecycles[server.id]?.liveConnection == nil {
            try? await connectIfNeeded(server)
        }

        if let registered = toolsByName[name] {
            return registered
        }

        let lifecycle = lifecycles[server.id] ?? .idle
        guard lifecycle.liveConnection != nil, lifecycle.toolCount == 0 else {
            return nil
        }

        return MCPRegisteredTool(
            serverID: server.id,
            serverName: server.name,
            prefixedName: name,
            originalName: originalToolName(fromPrefixedName: name, server: server),
            title: nil,
            description: nil,
            inputSchema: .object([:]),
            outputSchema: nil,
            annotations: nil,
            icons: nil,
            meta: nil
        )
    }

    func originalToolName(fromPrefixedName name: String, server: MCPServerConfig) -> String {
        let prefix = effectiveToolPrefix(for: server)
        let prefixWithSeparator = prefix + "_"
        guard name.hasPrefix(prefixWithSeparator) else {
            return name
        }
        return String(name.dropFirst(prefixWithSeparator.count))
    }

    func inferredServer(forPrefixedToolName name: String) -> MCPServerConfig? {
        configuredServers.first { name.hasPrefix(effectiveToolPrefix(for: $0) + "_") }
    }

    func inferredServerName(forPrefixedToolName name: String, from servers: [MCPServerSummary]) -> String? {
        if let configuredServer = inferredServer(forPrefixedToolName: name) {
            return configuredServer.name
        }
        return servers.first { $0.tools?.contains(where: { $0.name == name }) == true }?.name
    }

    func registerTools(_ tools: [Tool], for server: MCPServerConfig, connection: MCPClientConnection) {
        removeRegisteredTools(for: server.id)

        let registeredTools = tools.map { tool in
            MCPRegisteredTool(
                serverID: server.id,
                serverName: server.name,
                prefixedName: server.prefixedToolName(for: tool.name),
                originalName: tool.name,
                title: tool.title,
                description: tool.description,
                inputSchema: MCPValueCodec.valueObjectToJSONValue(tool.inputSchema),
                outputSchema: tool.outputSchema.map(MCPValueCodec.valueObjectToJSONValue),
                annotations: MCPValueCodec.toolAnnotations(tool.annotations),
                icons: tool.icons?.map(MCPValueCodec.toolIcon),
                meta: tool._meta.map(MCPValueCodec.metadataToJSONValue)
            )
        }

        for tool in registeredTools {
            toolsByName[tool.prefixedName] = tool
        }

        lifecycles[server.id] = .connected(
            connection: connection,
            toolCount: registeredTools.count,
            toolNames: registeredTools.map(\.prefixedName),
            lastError: nil
        )
    }

    func removeRegisteredTools(for serverID: UUID) {
        toolsByName = toolsByName.filter { $0.value.serverID != serverID }
    }

    func recordConnectionError(_ error: Error, for server: MCPServerConfig) {
        removeRegisteredTools(for: server.id)
        lifecycles[server.id] = .disconnected(
            lastError: error.localizedDescription,
            toolCount: 0,
            toolNames: []
        )
    }

    func toolDescriptors(for server: MCPServerConfig, lifecycle: MCPServerLifecycle) -> [MCPToolDescriptor] {
        let registeredTools = toolsByName.values
            .filter { $0.serverID == server.id }
            .sorted { $0.prefixedName < $1.prefixedName }
            .map(\.descriptor)
        if !registeredTools.isEmpty {
            return registeredTools
        }

        return lifecycle.toolNames.sorted().map {
            MCPToolDescriptor(name: $0, description: nil, inputSchema: .object(["type": .string("object")]))
        }
    }

    func currentServerSummaries() -> [MCPServerSummary] {
        configuredServers.map { server in
            let lifecycle = lifecycles[server.id] ?? .idle
            return MCPServerSummary(
                id: server.id,
                name: server.name,
                connected: lifecycle.isConnected,
                toolCount: lifecycle.toolCount,
                lastError: lifecycle.lastError,
                tools: toolDescriptors(for: server, lifecycle: lifecycle)
            )
        }
    }

    private func effectiveToolPrefix(for server: MCPServerConfig) -> String {
        server.toolPrefix.isEmpty ? MCPServerConfig.sanitizedToolPrefix(server.name) : server.toolPrefix
    }
}
