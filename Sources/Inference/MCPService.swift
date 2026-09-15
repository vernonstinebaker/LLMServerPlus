import Foundation
import LLMServerModels
import MCP
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

public protocol MCPService: Sendable {
    func status() async throws -> MCPStatusResponse
    func serverStatus(name: String) async -> MCPServerSummary?
    func listTools() async throws -> MCPToolsResponse
    func listToolsForServer(_ name: String) async throws -> MCPServerSummary
    func searchTools(query: String, limit: Int, server: String?) async throws -> MCPToolSearchResponse
    func callTool(name: String, arguments: JSONValue?) async throws -> MCPCallResponse

    // Proxy Methods
    func startProxyServer() async throws
    func stopProxyServer() async
    func handleProxyRequest(method: String, path: String, headers: [String: String], body: Data?) async -> HTTPResponse?
}

public final actor MCPServiceManager: MCPService {
    private struct RegisteredTool {
        let serverID: UUID
        let serverName: String
        let prefixedName: String
        let originalName: String
        let title: String?
        let description: String?
        let inputSchema: JSONValue
        let outputSchema: JSONValue?
        let annotations: MCPToolDescriptor.Annotations?
        let icons: [MCPToolDescriptor.Icon]?
        let meta: JSONValue?
    }

    private struct ConnectionAttempt {
        let id: UUID
        let task: Task<Void, Error>
    }

    private enum ClientConnection {
        case stdio(Process, StdioTransport, Client)
        case http(HTTPClientTransport, Client)

        var client: Client {
            switch self {
            case let .stdio(_, _, client), let .http(_, client):
                client
            }
        }

        func disconnect() async {
            switch self {
            case let .stdio(process, _, client):
                await Self.stop(process)
                await client.disconnect()
            case let .http(_, client):
                await client.disconnect()
            }
        }

        static func stop(_ process: Process) async {
            guard process.isRunning else { return }

            process.terminate()
            await waitForExit(of: process, timeout: .milliseconds(250))
            guard process.isRunning else { return }

            process.interrupt()
            await waitForExit(of: process, timeout: .milliseconds(250))
            guard process.isRunning else { return }

            kill(process.processIdentifier, SIGKILL)
            await waitForExit(of: process, timeout: .milliseconds(250))
        }

        private static func waitForExit(of process: Process, timeout: Duration) async {
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: timeout)
            while process.isRunning, clock.now < deadline {
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    private let connectTimeout: Duration
    private let appLauncher: @Sendable (URL) throws -> Void
    /// Host header patterns the MCP Streamable-HTTP proxy accepts. `["*"]` accepts
    /// any Host (used when the server is exposed to the network); loopback-only
    /// patterns preserve the swift-sdk's default DNS-rebinding protection.
    /// See ``MCPServiceManager/makeTransport(allowedHosts:)``.
    private let mcpAllowedHosts: [String]
    private var configuredServers: [MCPServerConfig] = []
    private var states: [UUID: MCPServerState] = [:]
    private var connections: [UUID: ClientConnection] = [:]
    private var connectionAttempts: [UUID: ConnectionAttempt] = [:]
    private var toolsByName: [String: RegisteredTool] = [:]
    private var proxyRuntime: ProxyRuntime?
    /// Test seam: number of SDK proxy servers created by this manager.
    private(set) var proxyCreations = 0

    /// The single retained proxy server, its transport, and the task that owns
    /// the SDK server's lifetime. Created once by ``startProxyServer()``, torn
    /// down by ``stopProxyServer()`` — never per request.
    private struct ProxyRuntime {
        let server: Server
        let transport: StatelessHTTPServerTransport
        let ownerTask: Task<Void, Never>
    }

    /// Loopback-only Host patterns — the swift-sdk's `OriginValidator.localhost()`
    /// defaults — used when no explicit allowlist is provided.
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
        states = Dictionary(uniqueKeysWithValues: configuredServers.map { ($0.id, MCPServerState(id: $0.id)) })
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
        states = Dictionary(uniqueKeysWithValues: configuredServers.map {
            ($0.id, initialStates[$0.id] ?? MCPServerState(id: $0.id))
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

        states = Dictionary(uniqueKeysWithValues: configuredServers.map { server in
            let summary = summariesByID[server.id] ?? summariesByName[server.name]
            return (
                server.id,
                MCPServerState(
                    id: server.id,
                    isConnected: summary?.connected ?? false,
                    toolCount: summary?.toolCount ?? 0,
                    toolNames: summary?.tools?.map(\.name) ?? [],
                    lastError: summary?.lastError
                )
            )
        })

        for server in configuredServers {
            guard let summary = summariesByID[server.id] ?? summariesByName[server.name] else {
                continue
            }

            for tool in summary.tools ?? [] {
                let registeredTool = RegisteredTool(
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
                toolsByName[registeredTool.prefixedName] = registeredTool
            }
        }
    }

    /// Contract: POST-only stateless MCP over Streamable-HTTP. The swift-sdk's
    /// `StatelessHTTPServerTransport` (json-only Accept) rejects SSE/GET
    /// negotiation with 405/406 responses, which is the documented behavior —
    /// clients that require SSE streams are incompatible by design.
    public func startProxyServer() async throws {
        guard proxyRuntime == nil else { return }
        let transport = Self.makeTransport(allowedHosts: mcpAllowedHosts)
        let server = Server(
            name: "LLMServerPlus MCP Proxy",
            version: "0.1.0",
            capabilities: .init(tools: .init(listChanged: true))
        )

        await server.withMethodHandler(ListTools.self) { _ in
            let response = await self.currentToolsForMCP()
            return .init(tools: response)
        }

        await server.withMethodHandler(CallTool.self) { params in
            do {
                let arguments = params.arguments.map { Self.valueObjectToJSONValue(.object($0)) }
                let response = try await self.callTool(name: params.name, arguments: arguments)
                return .init(
                    content: response.content.map(Self.toMCPContent),
                    structuredContent: response.structuredContent.map(Self.jsonValueToMCPValue),
                    isError: response.isError,
                    _meta: response.meta.map(Self.jsonValueToMCPValue).flatMap { value in
                        guard case let .object(fields) = value else { return nil }
                        return Metadata(additionalFields: fields)
                    }
                )
            } catch {
                return .init(
                    content: [.text(text: error.localizedDescription, annotations: nil, _meta: nil)],
                    isError: true
                )
            }
        }

        let ownerTask = Task.detached(priority: .userInitiated) { [server] in
            do {
                try await server.start(transport: transport)
            } catch {
                print("Failed to start MCP proxy server: \(error)")
                return
            }
            await server.waitUntilCompleted()
        }
        proxyCreations += 1
        proxyRuntime = ProxyRuntime(server: server, transport: transport, ownerTask: ownerTask)
    }

    public func stopProxyServer() async {
        if let runtime = proxyRuntime {
            runtime.ownerTask.cancel()
            await runtime.server.stop()
        }
        proxyRuntime = nil
        await disconnectAllConnections()
        states = Dictionary(uniqueKeysWithValues: configuredServers.map { ($0.id, MCPServerState(id: $0.id)) })
    }

    /// Builds the Streamable-HTTP transport for the MCP proxy, with a Host header
    /// allowlist controlled by the caller.
    ///
    /// The swift-sdk's `StatelessHTTPServerTransport()` default enforces
    /// `OriginValidator.localhost()`, which rejects any `Host` header that isn't
    /// `localhost`/`127.0.0.1`/`[::1]` with HTTP 421. That breaks remote MCP clients
    /// (e.g. a nullclaw instance connecting over Tailscale) even when the HTTP server
    /// is intentionally exposed (`--expose` / `listenHost == "0.0.0.0"`).
    ///
    /// - Parameter allowedHosts: Host patterns in the swift-sdk's format
    ///   (`host:port` or `host:*`). The sentinel `["*"]` disables Host validation
    ///   entirely (for network-exposed deployments); loopback patterns preserve the
    ///   default DNS-rebinding protection. Each host pattern is also mirrored as an
    ///   allowed `Origin` (`http://<host>`), matching `OriginValidator.localhost()`'s
    ///   own host↔origin pairing.
    /// - Returns: A `StatelessHTTPServerTransport` whose pipeline keeps the SDK's
    ///   Accept / Content-Type / protocol-version checks but uses the custom
    ///   Origin validator.
    static func makeTransport(allowedHosts: [String]) -> StatelessHTTPServerTransport {
        let originValidator: OriginValidator = if allowedHosts == ["*"] {
            .disabled
        } else {
            OriginValidator(allowedHosts: allowedHosts, allowedOrigins: origins(for: allowedHosts))
        }

        let pipeline = StandardValidationPipeline(validators: [
            originValidator,
            AcceptHeaderValidator(mode: .jsonOnly),
            ContentTypeValidator(),
            ProtocolVersionValidator()
        ])
        return StatelessHTTPServerTransport(validationPipeline: pipeline)
    }

    /// Maps a list of host patterns (`host:port` / `host:*`) into the matching
    /// `OriginValidator` allowed-origin entries (`http://host:port` / `http://host:*`).
    private static func origins(for hostPatterns: [String]) -> [String] {
        hostPatterns.map { pattern in
            if pattern.contains("://") {
                return pattern
            }
            return "http://\(pattern)"
        }
    }

    public func handleProxyRequest(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?
    ) async -> HTTPResponse? {
        if proxyRuntime == nil {
            try? await startProxyServer()
        }
        guard let runtime = proxyRuntime else { return nil }

        // The stateless transport validates json-only Accept negotiation.
        // Only normalize when the client did not offer JSON; a client that
        // already includes application/json keeps its original header.
        var normalizedHeaders = headers
        let acceptKey = normalizedHeaders.keys.first { $0.caseInsensitiveCompare("accept") == .orderedSame }
        let offered = acceptKey.flatMap { normalizedHeaders[$0] } ?? ""
        if !offered.lowercased().contains("application/json") {
            normalizedHeaders["Accept"] = "application/json"
        }
        let request = HTTPRequest(method: method, headers: normalizedHeaders, body: body, path: path)
        return await runtime.transport.handleRequest(request)
    }

    private func disconnectAllConnections() async {
        let previousConnections = connections
        let previousAttempts = connectionAttempts
        connections.removeAll()
        connectionAttempts.removeAll()
        toolsByName.removeAll()

        for (_, attempt) in previousAttempts {
            attempt.task.cancel()
        }

        for (_, connection) in previousConnections {
            await connection.disconnect()
        }
    }

    private func recordConnectionError(_ error: Error, for server: MCPServerConfig) {
        removeRegisteredTools(for: server.id)
        states[server.id] = MCPServerState(
            id: server.id,
            isConnected: false,
            toolCount: 0,
            toolNames: [],
            lastError: error.localizedDescription
        )
    }

    public func listTools() async throws -> MCPToolsResponse {
        await ensureAutoConnectedServersAreConnected()

        let summaries = currentServerSummaries()

        let tools = Dictionary(uniqueKeysWithValues: summaries
            .flatMap { $0.tools ?? [] }
            .map { ($0.name, $0) })
            .values
            .sorted { $0.name < $1.name }
        return MCPToolsResponse(servers: summaries, tools: tools)
    }

    public func listToolsForServer(_ name: String) async throws -> MCPServerSummary {
        guard let server = configuredServers.first(where: { $0.name == name }) else {
            throw MCPServiceError.invalidConfiguration("Unknown MCP server: \(name)")
        }

        try? await connectIfNeeded(server)

        let state = states[server.id] ?? MCPServerState(id: server.id)
        let serverTools = toolDescriptors(for: server, state: state)

        return MCPServerSummary(
            id: server.id,
            name: server.name,
            connected: state.isConnected,
            toolCount: state.toolCount,
            lastError: state.lastError,
            tools: serverTools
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
        let state = states[server.id] ?? MCPServerState(id: server.id)
        return MCPServerSummary(
            id: server.id,
            name: server.name,
            connected: state.isConnected,
            toolCount: state.toolCount,
            lastError: state.lastError,
            tools: nil
        )
    }

    public func callTool(name: String, arguments: JSONValue?) async throws -> MCPCallResponse {
        let registeredTool = await registeredTool(named: name)
        let fallbackTool = registeredTool == nil ? await fallbackTool(named: name) : nil
        guard let resolvedTool = registeredTool ?? fallbackTool else {
            throw MCPServiceError.toolNotFound(name)
        }

        guard let server = configuredServers.first(where: { $0.id == resolvedTool.serverID }) else {
            throw MCPServiceError.serverNotConnected(resolvedTool.serverName)
        }

        if connections[resolvedTool.serverID] == nil {
            try await connectIfNeeded(server)
        }

        guard let connection = connections[resolvedTool.serverID] else {
            throw MCPServiceError.serverNotConnected(resolvedTool.serverName)
        }

        let argsObject = try Self.argumentsObject(from: arguments)

        let result = try await callTool(
            resolvedTool.originalName,
            arguments: argsObject,
            on: connection.client,
            timeout: server.toolCallTimeoutSeconds
        )
        return MCPCallResponse(
            content: result.content.map(Self.fromMCPContent),
            isError: result.isError ?? false,
            structuredContent: result.structuredContent.map(Self.valueObjectToJSONValue),
            meta: result._meta.map(Self.metadataToJSONValue)
        )
    }

    private func callTool(
        _ name: String,
        arguments: [String: Value]?,
        on client: Client,
        timeout: TimeInterval
    ) async throws -> CallTool.Result {
        let timeoutMilliseconds = max(1, Int64(timeout * 1000))
        let requestContext = try await client.send(CallTool.request(.init(name: name, arguments: arguments)))
        let resultTask = Task {
            try await requestContext.value
        }

        do {
            return try await withThrowingTaskGroup(of: CallTool.Result.self) { group in
                group.addTask {
                    try await resultTask.value
                }

                group.addTask {
                    try await Task.sleep(for: .milliseconds(timeoutMilliseconds))
                    resultTask.cancel()
                    try? await client.cancelRequest(requestContext.requestID, reason: "Tool call timed out")
                    throw MCPServiceError.toolCallTimeout(name)
                }

                guard let firstResult = try await group.next() else {
                    throw MCPServiceError.toolCallTimeout(name)
                }

                group.cancelAll()
                return firstResult
            }
        } catch is CancellationError {
            throw MCPServiceError.toolCallTimeout(name)
        } catch {
            resultTask.cancel()
            throw error
        }
    }

    private func registeredTool(named name: String) async -> RegisteredTool? {
        if toolsByName[name] == nil {
            await ensureAutoConnectedServersAreConnected()
        }

        if
            toolsByName[name] == nil,
            let server = inferredServer(forPrefixedToolName: name),
            let attempt = connectionAttempts[server.id]
        {
            _ = try? await attempt.task.value
        }

        if toolsByName[name] == nil {
            for (_, attempt) in connectionAttempts {
                _ = try? await attempt.task.value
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

    private func fallbackTool(named name: String) async -> RegisteredTool? {
        guard let server = inferredServer(forPrefixedToolName: name) else {
            return nil
        }

        if let attempt = connectionAttempts[server.id] {
            _ = try? await attempt.task.value
        }

        if connections[server.id] == nil {
            try? await connectIfNeeded(server)
        }

        if let registered = toolsByName[name] {
            return registered
        }

        let state = states[server.id] ?? MCPServerState(id: server.id)
        guard connections[server.id] != nil, state.toolCount == 0 else {
            return nil
        }

        return RegisteredTool(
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

    private func originalToolName(fromPrefixedName name: String, server: MCPServerConfig) -> String {
        let prefix = server.toolPrefix.isEmpty ? MCPServerConfig.sanitizedToolPrefix(server.name) : server.toolPrefix
        let prefixWithSeparator = prefix + "_"
        guard name.hasPrefix(prefixWithSeparator) else {
            return name
        }
        return String(name.dropFirst(prefixWithSeparator.count))
    }

    private func inferredServer(forPrefixedToolName name: String) -> MCPServerConfig? {
        configuredServers.first { server in
            let prefix = if server.toolPrefix.isEmpty {
                MCPServerConfig.sanitizedToolPrefix(server.name)
            } else {
                server.toolPrefix
            }
            return name.hasPrefix(prefix + "_")
        }
    }

    private func inferredServerName(forPrefixedToolName name: String, from servers: [MCPServerSummary]) -> String? {
        if let configuredServer = inferredServer(forPrefixedToolName: name) {
            return configuredServer.name
        }

        return servers.first(where: { summary in
            summary.tools?.contains(where: { $0.name == name }) == true
        })?.name
    }

    private static func argumentsObject(from arguments: JSONValue?) throws -> [String: Value]? {
        guard let arguments else {
            return nil
        }

        switch arguments {
        case let .object(object):
            return object.mapValues(jsonValueToMCPValue)
        case .null:
            return nil
        default:
            throw MCPServiceError.invalidArguments
        }
    }

    private func connect(_ server: MCPServerConfig) async throws {
        states[server.id] = MCPServerState(
            id: server.id,
            isConnected: false,
            toolCount: 0,
            toolNames: [],
            lastError: nil
        )

        let connection = try await makeConnection(server)
        do {
            let listed = try await connection.client.listTools()
            connections[server.id] = connection
            registerTools(listed.tools, for: server)
        } catch {
            await connection.disconnect()
            throw error
        }
    }

    private func registerTools(_ tools: [Tool], for server: MCPServerConfig) {
        removeRegisteredTools(for: server.id)

        let registeredTools = tools.map { tool in
            RegisteredTool(
                serverID: server.id,
                serverName: server.name,
                prefixedName: server.prefixedToolName(for: tool.name),
                originalName: tool.name,
                title: tool.title,
                description: tool.description,
                inputSchema: Self.valueObjectToJSONValue(tool.inputSchema),
                outputSchema: tool.outputSchema.map(Self.valueObjectToJSONValue),
                annotations: Self.toolAnnotations(tool.annotations),
                icons: tool.icons?.map(Self.toolIcon),
                meta: tool._meta.map(Self.metadataToJSONValue)
            )
        }

        for tool in registeredTools {
            toolsByName[tool.prefixedName] = tool
        }

        states[server.id] = MCPServerState(
            id: server.id,
            isConnected: true,
            toolCount: registeredTools.count,
            toolNames: registeredTools.map(\.prefixedName),
            lastError: nil
        )
    }

    private func removeRegisteredTools(for serverID: UUID) {
        toolsByName = toolsByName.filter { $0.value.serverID != serverID }
    }

    private func refreshRegisteredToolsFromConnections() async {
        for server in configuredServers where server.enabled {
            if connections[server.id] == nil {
                try? await connectIfNeeded(server)
            }
            guard let connection = connections[server.id] else {
                continue
            }
            do {
                let listed = try await connection.client.listTools()
                registerTools(listed.tools, for: server)
            } catch {
                await connection.disconnect()
                connections[server.id] = nil
                recordConnectionError(error, for: server)
            }
        }
    }

    private func ensureAutoConnectedServersAreConnected() async {
        for server in configuredServers where server.enabled && server.autoConnect {
            try? await connectIfNeeded(server)
        }
    }

    private func connectIfNeeded(_ server: MCPServerConfig) async throws {
        guard server.enabled else { return }

        if let state = states[server.id], state.isConnected {
            return
        }

        if let attempt = connectionAttempts[server.id] {
            do {
                try await attempt.task.value
                return
            } catch {
                recordConnectionError(error, for: server)
                throw error
            }
        }

        let attempt = ConnectionAttempt(
            id: UUID(),
            task: Task {
                try await self.connect(server)
            }
        )
        connectionAttempts[server.id] = attempt

        defer {
            if connectionAttempts[server.id]?.id == attempt.id {
                connectionAttempts[server.id] = nil
            }
        }

        do {
            try await attempt.task.value
        } catch {
            recordConnectionError(error, for: server)
            throw error
        }
    }

    private func connectSTDIOClient(
        _ client: Client,
        transport: StdioTransport,
        serverName: String
    ) async throws -> Initialize.Result {
        let result = await withTaskGroup(of: Result<Initialize.Result, Error>.self) { group in
            group.addTask {
                do {
                    let result = try await client.connect(transport: transport)
                    return .success(result)
                } catch {
                    return .failure(error)
                }
            }

            group.addTask {
                do {
                    try await Task.sleep(for: self.connectTimeout)
                    return .failure(MCPServiceError.connectionTimeout(serverName))
                } catch {
                    return .failure(error)
                }
            }

            guard let firstResult = await group.next() else {
                return Result<Initialize.Result, Error>.failure(MCPServiceError.connectionTimeout(serverName))
            }

            group.cancelAll()

            if case .failure = firstResult {
                await client.disconnect()
                while await group.next() != nil {}
            }

            return firstResult
        }

        return try result.get()
    }

    private func makeConnection(_ server: MCPServerConfig) async throws -> ClientConnection {
        let client = Client(name: "LLMServerPlus", version: "0.1.0")
        switch server.transport {
        case .stdio:
            guard let command = server.command, !command.isEmpty else {
                throw MCPServiceError.invalidConfiguration("Missing stdio command for \(server.name)")
            }
            let commandParts = server.arguments.isEmpty ? Self.splitLegacyCommandLine(command) : [command]
            guard let executable = commandParts.first, !executable.isEmpty else {
                throw MCPServiceError.invalidConfiguration("Missing stdio command for \(server.name)")
            }
            let executablePath = (executable as NSString).expandingTildeInPath
            let arguments = server.arguments.isEmpty ? Array(commandParts.dropFirst()) : server.arguments

            if let appBundleURL = Self.appBundleURL(forExecutablePath: executablePath) {
                try appLauncher(appBundleURL)
            }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.environment = ProcessInfo.processInfo.environment.merging(server.environment) { _, new in new }

            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = Pipe()
            try process.run()

            let transport = StdioTransport(
                input: .init(rawValue: stdoutPipe.fileHandleForReading.fileDescriptor),
                output: .init(rawValue: stdinPipe.fileHandleForWriting.fileDescriptor)
            )
            do {
                _ = try await connectSTDIOClient(client, transport: transport, serverName: server.name)
            } catch {
                await ClientConnection.stop(process)
                await client.disconnect()
                throw error
            }
            return .stdio(process, transport, client)

        case .streamableHTTP:
            guard let urlString = server.url, let url = URL(string: urlString) else {
                throw MCPServiceError.invalidConfiguration("Missing MCP URL for \(server.name)")
            }

            let transport = HTTPClientTransport(
                endpoint: url,
                streaming: true,
                requestModifier: { request in
                    var request = request
                    request.setValue(nil, forHTTPHeaderField: "MCP-Protocol-Version")
                    for (header, value) in server.headers {
                        request.setValue(value, forHTTPHeaderField: header)
                    }
                    return request
                }
            )
            _ = try await client.connect(transport: transport)
            return .http(transport, client)
        }
    }

    private static func splitLegacyCommandLine(_ input: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var quote: Character?
        var escaping = false

        for character in input {
            if escaping {
                current.append(character)
                escaping = false
                continue
            }

            if character == "\\" {
                escaping = true
                continue
            }

            if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                } else {
                    current.append(character)
                }
                continue
            }

            switch character {
            case "\"", "'":
                quote = character
            case " ", "\t", "\n":
                Self.finishLegacyCommandToken(&current, into: &parts)
            default:
                current.append(character)
            }
        }

        if escaping {
            current.append("\\")
        }

        Self.finishLegacyCommandToken(&current, into: &parts)
        return parts
    }

    private static func finishLegacyCommandToken(_ current: inout String, into parts: inout [String]) {
        guard !current.isEmpty else { return }
        parts.append(current)
        current.removeAll(keepingCapacity: true)
    }

    private static func appBundleURL(forExecutablePath executablePath: String) -> URL? {
        let executableURL = URL(fileURLWithPath: executablePath)
        var currentURL = executableURL.deletingLastPathComponent()

        while currentURL.path != "/" {
            if currentURL.pathExtension == "app" {
                return currentURL
            }
            currentURL.deleteLastPathComponent()
        }

        return nil
    }

    private static func launchAppBundleIfNeeded(_ appBundleURL: URL) throws {
        #if os(macOS)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-g", "-a", appBundleURL.path]
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            try process.run()
            process.waitUntilExit()

            guard process.terminationStatus == 0 else {
                throw MCPServiceError.invalidConfiguration("Failed to launch MCP app bundle at \(appBundleURL.path)")
            }
        #else
            _ = appBundleURL
        #endif
    }

    private func currentToolsForMCP() async -> [Tool] {
        toolsByName.values.sorted { $0.prefixedName < $1.prefixedName }.map { tool in
            Tool(
                name: tool.prefixedName,
                title: tool.title,
                description: tool.description,
                inputSchema: Self.jsonValueToMCPValue(Self.normalizedInputSchema(tool.inputSchema)),
                annotations: Self.mcpToolAnnotations(tool.annotations),
                outputSchema: tool.outputSchema.map(Self.jsonValueToMCPValue),
                icons: tool.icons?.map(Self.mcpIcon),
                _meta: tool.meta.map(Self.jsonValueToMCPValue).flatMap { value in
                    guard case let .object(fields) = value else { return nil }
                    return Metadata(additionalFields: fields)
                }
            )
        }
    }

    private static func normalizedInputSchema(_ schema: JSONValue) -> JSONValue {
        guard case var .object(obj) = schema else {
            return .object(["type": .string("object")])
        }
        if obj["type"] == nil {
            obj["type"] = .string("object")
        }
        return .object(obj)
    }

    private func toolDescriptors(for server: MCPServerConfig, state: MCPServerState) -> [MCPToolDescriptor] {
        let registeredTools = toolsByName.values
            .filter { $0.serverID == server.id }
            .sorted { $0.prefixedName < $1.prefixedName }
            .map {
                MCPToolDescriptor(
                    name: $0.prefixedName,
                    title: $0.title,
                    description: $0.description,
                    inputSchema: $0.inputSchema,
                    outputSchema: $0.outputSchema,
                    annotations: $0.annotations,
                    icons: $0.icons,
                    meta: $0.meta
                )
            }
        if !registeredTools.isEmpty {
            return registeredTools
        }

        return state.toolNames.sorted().map {
            MCPToolDescriptor(name: $0, description: nil, inputSchema: .object(["type": .string("object")]))
        }
    }

    private func currentServerSummaries() -> [MCPServerSummary] {
        configuredServers.map { server in
            let state = states[server.id] ?? MCPServerState(id: server.id)
            return MCPServerSummary(
                id: server.id,
                name: server.name,
                connected: state.isConnected,
                toolCount: state.toolCount,
                lastError: state.lastError,
                tools: toolDescriptors(for: server, state: state)
            )
        }
    }

    private static func toMCPContent(_ content: MCPCallResponse.Content) -> Tool.Content {
        switch content.type {
        case "resource":
            .resource(
                resource: .text(content.text ?? "", uri: content.uri ?? "", mimeType: content.mimeType),
                annotations: content.annotations.map(resourceAnnotations),
                _meta: content.meta.map(jsonValueToMCPValue).flatMap { value in
                    guard case let .object(fields) = value else { return nil }
                    return Metadata(additionalFields: fields)
                }
            )
        case "image":
            .image(
                data: content.data ?? "",
                mimeType: content.mimeType ?? "application/octet-stream",
                annotations: content.annotations.map(resourceAnnotations),
                _meta: content.meta.map(jsonValueToMCPValue).flatMap { value in
                    guard case let .object(fields) = value else { return nil }
                    return Metadata(additionalFields: fields)
                }
            )
        case "audio":
            .audio(
                data: content.data ?? "",
                mimeType: content.mimeType ?? "application/octet-stream",
                annotations: content.annotations.map(resourceAnnotations),
                _meta: content.meta.map(jsonValueToMCPValue).flatMap { value in
                    guard case let .object(fields) = value else { return nil }
                    return Metadata(additionalFields: fields)
                }
            )
        default:
            .text(
                text: content.text ?? "",
                annotations: content.annotations.map(resourceAnnotations),
                _meta: content.meta.map(jsonValueToMCPValue).flatMap { value in
                    guard case let .object(fields) = value else { return nil }
                    return Metadata(additionalFields: fields)
                }
            )
        }
    }

    private static func fromMCPContent(_ content: Tool.Content) -> MCPCallResponse.Content {
        switch content {
        case let .text(text, annotations, meta):
            return .init(
                type: "text",
                text: text,
                annotations: annotations.flatMap(Self.contentAnnotations),
                meta: meta.map(Self.metadataToJSONValue)
            )
        case let .image(data, mimeType, annotations, meta):
            return .init(
                type: "image",
                mimeType: mimeType,
                data: data,
                annotations: annotations.flatMap(Self.contentAnnotations),
                meta: meta.map(Self.metadataToJSONValue)
            )
        case let .audio(data, mimeType, annotations, meta):
            return .init(
                type: "audio",
                mimeType: mimeType,
                data: data,
                annotations: annotations.flatMap(Self.contentAnnotations),
                meta: meta.map(Self.metadataToJSONValue)
            )
        case let .resource(resource, annotations, meta):
            return .init(
                type: "resource",
                text: resource.text,
                mimeType: resource.mimeType,
                data: resource.blob,
                uri: resource.uri,
                annotations: annotations.flatMap(Self.contentAnnotations),
                meta: meta.map(Self.metadataToJSONValue)
            )
        case let .resourceLink(uri, name, title, description, mimeType, _):
            let text = [title, description, name].compactMap(\.self).joined(separator: " - ")
            return .init(type: "resource", text: text.isEmpty ? nil : text, mimeType: mimeType, uri: uri)
        }
    }

    private static func toolAnnotations(_ annotations: Tool.Annotations) -> MCPToolDescriptor.Annotations? {
        let mapped = MCPToolDescriptor.Annotations(
            title: annotations.title,
            readOnlyHint: annotations.readOnlyHint,
            destructiveHint: annotations.destructiveHint,
            idempotentHint: annotations.idempotentHint,
            openWorldHint: annotations.openWorldHint
        )
        return mapped.isEmpty ? nil : mapped
    }

    private static func mcpToolAnnotations(_ annotations: MCPToolDescriptor.Annotations?) -> Tool.Annotations {
        guard let annotations else { return nil }
        return Tool.Annotations(
            title: annotations.title,
            readOnlyHint: annotations.readOnlyHint,
            destructiveHint: annotations.destructiveHint,
            idempotentHint: annotations.idempotentHint,
            openWorldHint: annotations.openWorldHint
        )
    }

    private static func toolIcon(_ icon: Icon) -> MCPToolDescriptor.Icon {
        MCPToolDescriptor.Icon(
            src: icon.src,
            mimeType: icon.mimeType,
            sizes: icon.sizes,
            theme: icon.theme?.rawValue
        )
    }

    private static func mcpIcon(_ icon: MCPToolDescriptor.Icon) -> Icon {
        Icon(
            src: icon.src,
            mimeType: icon.mimeType,
            sizes: icon.sizes,
            theme: icon.theme.flatMap(Icon.Theme.init(rawValue:))
        )
    }

    private static func contentAnnotations(
        _ annotations: Resource.Annotations?
    ) -> MCPCallResponse.Content.Annotations? {
        guard let annotations else { return nil }
        return .init(
            audience: annotations.audience?.map(\.rawValue),
            priority: annotations.priority,
            lastModified: annotations.lastModified
        )
    }

    private static func resourceAnnotations(
        _ annotations: MCPCallResponse.Content.Annotations
    ) -> Resource.Annotations {
        Resource.Annotations(
            audience: annotations.audience?.compactMap(Resource.Annotations.Audience.init(rawValue:)),
            priority: annotations.priority,
            lastModified: annotations.lastModified
        )
    }

    private static func metadataToJSONValue(_ metadata: Metadata) -> JSONValue {
        .object(metadata.fields.mapValues(valueObjectToJSONValue))
    }

    private static func jsonValueToMCPValue(_ value: JSONValue) -> Value {
        switch value {
        case .null:
            return .null
        case let .bool(bool):
            return .bool(bool)
        case let .number(number):
            if number.rounded() == number {
                return .int(Int(number))
            }
            return .double(number)
        case let .string(string):
            return .string(string)
        case let .array(array):
            return .array(array.map(jsonValueToMCPValue))
        case let .object(object):
            return .object(object.mapValues(jsonValueToMCPValue))
        }
    }

    private static func valueObjectToJSONValue(_ value: Value) -> JSONValue {
        switch value {
        case .null:
            .null
        case let .bool(bool):
            .bool(bool)
        case let .int(int):
            .number(Double(int))
        case let .double(double):
            .number(double)
        case let .string(string):
            .string(string)
        case let .data(_, data):
            .string(data.base64EncodedString())
        case let .array(array):
            .array(array.map(valueObjectToJSONValue))
        case let .object(object):
            .object(object.mapValues(valueObjectToJSONValue))
        }
    }
}

public enum MCPServiceError: Error, Sendable, LocalizedError {
    case invalidConfiguration(String)
    case toolNotFound(String)
    case serverNotConnected(String)
    case invalidArguments
    case connectionTimeout(String)
    case toolCallTimeout(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidConfiguration(detail):
            detail
        case let .toolNotFound(name):
            "MCP tool not found: \(name)"
        case let .serverNotConnected(name):
            "MCP server not connected: \(name)"
        case .invalidArguments:
            "MCP tool arguments must be a JSON object"
        case let .connectionTimeout(name):
            "MCP server \(name) did not respond within 10 seconds — check command and environment variables"
        case let .toolCallTimeout(name):
            "MCP tool call timed out: \(name)"
        }
    }
}
