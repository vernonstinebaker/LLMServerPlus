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
    func searchTools(query: String, limit: Int, server: String?) async throws -> MCPToolSearchResponse
    func callTool(name: String, arguments: JSONValue?) async throws -> MCPCallResponse

    func startProxyServer() async throws
    func stopProxyServer() async
    func handleProxyRequest(method: String, path: String, headers: [String: String], body: Data?) async -> HTTPResponse?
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

struct MCPRegisteredTool {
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

    var descriptor: MCPToolDescriptor {
        MCPToolDescriptor(
            name: prefixedName,
            title: title,
            description: description,
            inputSchema: inputSchema,
            outputSchema: outputSchema,
            annotations: annotations,
            icons: icons,
            meta: meta
        )
    }
}

enum MCPClientConnection {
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

enum MCPServerLifecycle {
    case disconnected(lastError: String?, toolCount: Int, toolNames: [String])
    case connecting(attemptID: UUID, task: Task<Void, Error>, toolNames: [String])
    case connected(connection: MCPClientConnection?, toolCount: Int, toolNames: [String], lastError: String?)

    static var idle: MCPServerLifecycle {
        .disconnected(lastError: nil, toolCount: 0, toolNames: [])
    }

    init(state: MCPServerState) {
        if state.isConnected {
            self = .connected(
                connection: nil,
                toolCount: state.toolCount,
                toolNames: state.toolNames,
                lastError: state.lastError
            )
        } else {
            self = .disconnected(
                lastError: state.lastError,
                toolCount: state.toolCount,
                toolNames: state.toolNames
            )
        }
    }

    var isConnected: Bool {
        switch self {
        case .connected:
            true
        case .disconnected, .connecting:
            false
        }
    }

    var liveConnection: MCPClientConnection? {
        switch self {
        case let .connected(connection, _, _, _):
            connection
        case .disconnected, .connecting:
            nil
        }
    }

    var toolCount: Int {
        switch self {
        case let .disconnected(_, toolCount, _), let .connected(_, toolCount, _, _):
            toolCount
        case .connecting:
            0
        }
    }

    var toolNames: [String] {
        switch self {
        case let .disconnected(_, _, toolNames),
             let .connecting(_, _, toolNames),
             let .connected(_, _, toolNames, _):
            toolNames
        }
    }

    var lastError: String? {
        switch self {
        case let .disconnected(lastError, _, _), let .connected(_, _, _, lastError):
            lastError
        case .connecting:
            nil
        }
    }

    var activeAttempt: (id: UUID, task: Task<Void, Error>)? {
        switch self {
        case let .connecting(attemptID, task, _):
            (attemptID, task)
        case .disconnected, .connected:
            nil
        }
    }
}
