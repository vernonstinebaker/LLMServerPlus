import Foundation
import LLMServerModels
import MCP

public final actor MCPServiceManager: MCPService {
    let connectTimeout: Duration
    let appLauncher: @Sendable (URL) throws -> Void
    let mcpAllowedHosts: [String]
    let configuredServers: [MCPServerConfig]
    var lifecycles: [UUID: MCPServerLifecycle] = [:]
    var toolsByName: [String: MCPRegisteredTool] = [:]

    static let loopbackMCPAllowedHosts: [String] = ["127.0.0.1:*", "localhost:*", "[::1]:*"]

    public init(
        configuredServers: [MCPServerConfig] = [],
        connectTimeout: Duration = .seconds(10),
        mcpAllowedHosts: [String]? = nil,
        appLauncher: (@Sendable (URL) throws -> Void)? = nil
    ) {
        self.connectTimeout = connectTimeout
        self.appLauncher = appLauncher ?? Self.launchAppBundleIfNeeded
        self.mcpAllowedHosts = mcpAllowedHosts ?? Self.loopbackMCPAllowedHosts
        self.configuredServers = configuredServers
        lifecycles = Dictionary(uniqueKeysWithValues: configuredServers.map { ($0.id, .idle) })
    }

    public init(
        configuredServers: [MCPServerConfig],
        connectTimeout: Duration = .seconds(10),
        initialStates: [UUID: MCPServerState],
        mcpAllowedHosts: [String]? = nil,
        appLauncher: (@Sendable (URL) throws -> Void)? = nil
    ) {
        self.connectTimeout = connectTimeout
        self.appLauncher = appLauncher ?? Self.launchAppBundleIfNeeded
        self.mcpAllowedHosts = mcpAllowedHosts ?? Self.loopbackMCPAllowedHosts
        self.configuredServers = configuredServers
        lifecycles = Dictionary(uniqueKeysWithValues: configuredServers.map { server in
            let state = initialStates[server.id] ?? MCPServerState(id: server.id)
            return (server.id, MCPServerLifecycle(state: state))
        })
    }

    public init(
        configuredServers: [MCPServerConfig],
        connectTimeout: Duration = .seconds(10),
        initialSummaries: [MCPServerSummary],
        mcpAllowedHosts: [String]? = nil,
        appLauncher: (@Sendable (URL) throws -> Void)? = nil
    ) {
        self.connectTimeout = connectTimeout
        self.appLauncher = appLauncher ?? Self.launchAppBundleIfNeeded
        self.mcpAllowedHosts = mcpAllowedHosts ?? Self.loopbackMCPAllowedHosts
        self.configuredServers = configuredServers
        let summariesByID = Dictionary(uniqueKeysWithValues: initialSummaries.map { ($0.id, $0) })
        let summariesByName = Dictionary(uniqueKeysWithValues: initialSummaries.map { ($0.name, $0) })

        lifecycles = Dictionary(uniqueKeysWithValues: configuredServers.map { server in
            let summary = summariesByID[server.id] ?? summariesByName[server.name]
            let state = MCPServerState(
                id: server.id,
                isConnected: summary?.connected ?? false,
                toolCount: summary?.toolCount ?? 0,
                toolNames: summary?.tools?.map(\.name) ?? [],
                lastError: summary?.lastError
            )
            return (server.id, MCPServerLifecycle(state: state))
        })

        for server in configuredServers {
            guard let summary = summariesByID[server.id] ?? summariesByName[server.name] else {
                continue
            }
            for tool in summary.tools ?? [] {
                let registered = MCPRegisteredTool(
                    serverID: server.id,
                    serverName: server.name,
                    prefixedName: server.prefixedToolName(for: tool.name),
                    originalName: tool.name,
                    title: tool.title,
                    description: tool.description,
                    inputSchema: tool.inputSchema,
                    outputSchema: tool.outputSchema,
                    annotations: tool.annotations,
                    icons: tool.icons,
                    meta: tool.meta
                )
                toolsByName[registered.prefixedName] = registered
            }
        }
    }

    public func startProxyServer() async throws {}

    public func stopProxyServer() async {
        await disconnectAllConnections()
        lifecycles = Dictionary(uniqueKeysWithValues: configuredServers.map { ($0.id, .idle) })
    }

    public func listTools() async throws -> MCPToolsResponse {
        await ensureAutoConnectedServersAreConnected()
        let summaries = currentServerSummaries()
        let tools = Dictionary(
            uniqueKeysWithValues: summaries.flatMap { $0.tools ?? [] }.map { ($0.name, $0) }
        )
        .values
        .sorted { $0.name < $1.name }
        return MCPToolsResponse(servers: summaries, tools: tools)
    }

    public func listToolsForServer(_ name: String) async throws -> MCPServerSummary {
        guard let server = configuredServers.first(where: { $0.name == name }) else {
            throw MCPServiceError.invalidConfiguration("Unknown MCP server: \(name)")
        }

        try? await connectIfNeeded(server)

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

    public func searchTools(query: String, limit: Int, server: String?) async throws -> MCPToolSearchResponse {
        let response = try await listTools()
        let index = MCPToolSearchIndex(tools: response.tools.compactMap { tool in
            guard let serverName = inferredServerName(forPrefixedToolName: tool.name, from: response.servers) else {
                return nil
            }
            return MCPToolSearchDocument(tool: tool, serverName: serverName)
        })
        return MCPToolSearchResponse(query: query, results: index.search(query: query, limit: limit, server: server))
    }

    public func status() async throws -> MCPStatusResponse {
        MCPStatusResponse(servers: currentServerSummaries())
    }

    public func serverStatus(name: String) async -> MCPServerSummary? {
        guard let server = configuredServers.first(where: { $0.name == name }) else {
            return nil
        }
        let lifecycle = lifecycles[server.id] ?? .idle
        return MCPServerSummary(
            id: server.id,
            name: server.name,
            connected: lifecycle.isConnected,
            toolCount: lifecycle.toolCount,
            lastError: lifecycle.lastError,
            tools: nil
        )
    }

    public func callTool(name: String, arguments: JSONValue?) async throws -> MCPCallResponse {
        let registered = await registeredTool(named: name)
        let resolved = if let registered { registered } else { await fallbackTool(named: name) }
        guard let resolvedTool = resolved else {
            throw MCPServiceError.toolNotFound(name)
        }
        guard let server = configuredServers.first(where: { $0.id == resolvedTool.serverID }) else {
            throw MCPServiceError.serverNotConnected(resolvedTool.serverName)
        }

        if lifecycles[resolvedTool.serverID]?.liveConnection == nil {
            try await connectIfNeeded(server)
        }
        guard let connection = lifecycles[resolvedTool.serverID]?.liveConnection else {
            throw MCPServiceError.serverNotConnected(resolvedTool.serverName)
        }

        let argsObject = try MCPValueCodec.argumentsObject(from: arguments)
        let result = try await invokeTool(
            resolvedTool.originalName,
            arguments: argsObject,
            on: connection.client,
            timeout: server.toolCallTimeoutSeconds
        )
        return MCPCallResponse(
            content: result.content.map(MCPValueCodec.fromMCPContent),
            isError: result.isError ?? false,
            structuredContent: result.structuredContent.map(MCPValueCodec.valueObjectToJSONValue),
            meta: result._meta.map(MCPValueCodec.metadataToJSONValue)
        )
    }
}
