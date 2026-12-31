import Foundation
import LLMServerModels
import MCP

extension MCPServiceManager {
    func disconnectAllConnections() async {
        let snapshot = lifecycles.values
        lifecycles.removeAll()
        toolsByName.removeAll()

        var liveConnections: [MCPClientConnection] = []
        for lifecycle in snapshot {
            switch lifecycle {
            case .disconnected:
                break
            case let .connecting(_, task, _):
                task.cancel()
            case let .connected(connection, _, _, _):
                if let connection {
                    liveConnections.append(connection)
                }
            }
        }

        for connection in liveConnections {
            await connection.disconnect()
        }
    }

    func refreshRegisteredToolsFromConnections() async {
        for server in configuredServers where server.enabled {
            if lifecycles[server.id]?.liveConnection == nil {
                try? await connectIfNeeded(server)
            }
            guard let connection = lifecycles[server.id]?.liveConnection else {
                continue
            }
            do {
                let listed = try await connection.client.listTools()
                registerTools(listed.tools, for: server, connection: connection)
            } catch {
                await connection.disconnect()
                recordConnectionError(error, for: server)
            }
        }
    }

    func ensureAutoConnectedServersAreConnected() async {
        for server in configuredServers where server.enabled && server.autoConnect {
            try? await connectIfNeeded(server)
        }
    }

    func connectIfNeeded(_ server: MCPServerConfig) async throws {
        guard server.enabled else { return }

        if lifecycles[server.id]?.isConnected == true {
            return
        }

        if let (_, task) = lifecycles[server.id]?.activeAttempt {
            do {
                try await task.value
                return
            } catch {
                recordConnectionError(error, for: server)
                throw error
            }
        }

        let attemptID = UUID()
        let task = Task { try await self.connect(server) }
        lifecycles[server.id] = .connecting(
            attemptID: attemptID,
            task: task,
            toolNames: lifecycles[server.id]?.toolNames ?? []
        )

        defer {
            if lifecycles[server.id]?.activeAttempt?.id == attemptID {
                lifecycles[server.id] = .idle
            }
        }

        do {
            try await task.value
        } catch {
            recordConnectionError(error, for: server)
            throw error
        }
    }

    private func connect(_ server: MCPServerConfig) async throws {
        let connection = try await makeConnection(server)
        do {
            let listed = try await connection.client.listTools()
            registerTools(listed.tools, for: server, connection: connection)
        } catch {
            await connection.disconnect()
            throw error
        }
    }

    private func connectSTDIOClient(
        _ client: Client,
        transport: StdioTransport,
        serverName: String
    ) async throws -> Client.ConnectionInfo {
        let result = await withTaskGroup(of: Result<Client.ConnectionInfo, Error>.self) { group in
            group.addTask {
                do {
                    return try await .success(client.connect(transport: transport))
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
                return Result<Client.ConnectionInfo, Error>.failure(MCPServiceError.connectionTimeout(serverName))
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

    private func makeConnection(_ server: MCPServerConfig) async throws -> MCPClientConnection {
        // Every configured MCP server is initialize-era (2025-11-25); the SDK
        // 1.0 default `automatic` mode spends `discoveryTimeout` (10 s) waiting
        // on `server/discover` before falling back to `initialize`.
        let client = Client(
            name: "LLMServerPlus",
            version: "0.1.0",
            configuration: Client.Configuration(protocolMode: .handshake)
        )
        switch server.transport {
        case .stdio:
            return try await makeSTDIOConnection(server, client: client)
        case .streamableHTTP:
            return try await makeHTTPConnection(server, client: client)
        }
    }

    private func makeSTDIOConnection(_ server: MCPServerConfig, client: Client) async throws -> MCPClientConnection {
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
        process.standardError = FileHandle.nullDevice
        try process.run()

        let transport = StdioTransport(
            input: .init(rawValue: stdoutPipe.fileHandleForReading.fileDescriptor),
            output: .init(rawValue: stdinPipe.fileHandleForWriting.fileDescriptor)
        )
        do {
            _ = try await connectSTDIOClient(client, transport: transport, serverName: server.name)
        } catch {
            await MCPClientConnection.stop(process)
            await client.disconnect()
            throw error
        }
        return .stdio(process, transport, client)
    }

    private func makeHTTPConnection(_ server: MCPServerConfig, client: Client) async throws -> MCPClientConnection {
        guard let urlString = server.url, let url = URL(string: urlString) else {
            throw MCPServiceError.invalidConfiguration("Missing MCP URL for \(server.name)")
        }

        let transport = HTTPClientTransport(
            endpoint: url,
            opensStandaloneStream: true,
            requestModifier: { (request: inout URLRequest) in
                request.setValue(nil, forHTTPHeaderField: "MCP-Protocol-Version")
                for (header, value) in server.headers {
                    request.setValue(value, forHTTPHeaderField: header)
                }
            }
        )
        _ = try await client.connect(transport: transport)
        return .http(transport, client)
    }

    static func splitLegacyCommandLine(_ input: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var quote: Character?
        var escaping = false

        for character in input {
            if escaping {
                current.append(character)
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                } else {
                    current.append(character)
                }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == " " || character == "\t" || character == "\n" {
                finishLegacyCommandToken(&current, into: &parts)
            } else {
                current.append(character)
            }
        }

        if escaping {
            current.append("\\")
        }
        finishLegacyCommandToken(&current, into: &parts)
        return parts
    }

    private static func finishLegacyCommandToken(_ current: inout String, into parts: inout [String]) {
        guard !current.isEmpty else { return }
        parts.append(current)
        current.removeAll(keepingCapacity: true)
    }

    private static func appBundleURL(forExecutablePath executablePath: String) -> URL? {
        var currentURL = URL(fileURLWithPath: executablePath).deletingLastPathComponent()
        while currentURL.path != "/" {
            if currentURL.pathExtension == "app" {
                return currentURL
            }
            currentURL.deleteLastPathComponent()
        }
        return nil
    }

    static func launchAppBundleIfNeeded(_ appBundleURL: URL) throws {
        #if os(macOS)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-g", "-a", appBundleURL.path]
            process.standardOutput = Pipe()
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()

            guard process.terminationStatus == 0 else {
                throw MCPServiceError.invalidConfiguration("Failed to launch MCP app bundle at \(appBundleURL.path)")
            }
        #else
            _ = appBundleURL
        #endif
    }
}
