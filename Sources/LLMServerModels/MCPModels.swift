import Foundation

public struct MCPServerConfig: Codable, Sendable, Equatable, Identifiable {
    public enum Transport: String, Codable, Sendable {
        case stdio
        case streamableHTTP = "streamable_http"
    }

    public let id: UUID
    public let name: String
    public let enabled: Bool
    public let transport: Transport
    public let command: String?
    public let arguments: [String]
    public let environment: [String: String]
    public let url: String?
    public let headers: [String: String]
    public let autoConnect: Bool
    public let toolPrefix: String
    public let toolCallTimeoutSeconds: TimeInterval

    public init(
        id: UUID = UUID(),
        name: String,
        enabled: Bool = true,
        transport: Transport,
        command: String? = nil,
        arguments: [String] = [],
        environment: [String: String] = [:],
        url: String? = nil,
        headers: [String: String] = [:],
        autoConnect: Bool = true,
        toolPrefix: String? = nil,
        toolCallTimeoutSeconds: TimeInterval = 45
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.transport = transport
        self.command = command
        self.arguments = arguments
        self.environment = environment
        self.url = url
        self.headers = headers
        self.autoConnect = autoConnect
        self.toolPrefix = toolPrefix ?? MCPServerConfig.sanitizedToolPrefix(name)
        self.toolCallTimeoutSeconds = toolCallTimeoutSeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try (c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        enabled = try (c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        transport = try c.decode(Transport.self, forKey: .transport)
        command = try c.decodeIfPresent(String.self, forKey: .command)
        arguments = try (c.decodeIfPresent([String].self, forKey: .arguments)) ?? []
        environment = try (c.decodeIfPresent([String: String].self, forKey: .environment)) ?? [:]
        url = try c.decodeIfPresent(String.self, forKey: .url)
        headers = try (c.decodeIfPresent([String: String].self, forKey: .headers)) ?? [:]
        autoConnect = try (c.decodeIfPresent(Bool.self, forKey: .autoConnect)) ?? true
        let rawPrefix = try c.decodeIfPresent(String.self, forKey: .toolPrefix)
        toolPrefix = rawPrefix ?? MCPServerConfig.sanitizedToolPrefix(name)
        toolCallTimeoutSeconds = try (c.decodeIfPresent(TimeInterval.self, forKey: .toolCallTimeoutSeconds)) ?? 45
    }

    public static func sanitizedToolPrefix(_ name: String) -> String {
        let lowered = name.lowercased()
        let replaced = lowered.replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
        let filtered = replaced.filter { $0.isLetter || $0.isNumber || $0 == "_" }
        return filtered.isEmpty ? "mcp" : filtered
    }

    public func prefixedToolName(for toolName: String) -> String {
        let prefix = toolPrefix.isEmpty ? Self.sanitizedToolPrefix(name) : toolPrefix
        if toolName.hasPrefix(prefix + "_") {
            return toolName
        }
        return "\(prefix)_\(toolName)"
    }
}

public struct MCPServerState: Sendable, Equatable {
    public let id: UUID
    public let isConnected: Bool
    public let isConnecting: Bool
    public let toolCount: Int
    public let toolNames: [String]
    public let lastError: String?

    public init(
        id: UUID,
        isConnected: Bool = false,
        isConnecting: Bool = false,
        toolCount: Int = 0,
        toolNames: [String] = [],
        lastError: String? = nil
    ) {
        self.id = id
        self.isConnected = isConnected
        self.isConnecting = isConnecting
        self.toolCount = toolCount
        self.toolNames = toolNames
        self.lastError = lastError
    }
}

public struct MCPToolDescriptor: Codable, Sendable, Equatable {
    public let name: String
    public let description: String?
    public let inputSchema: JSONValue

    public init(name: String, description: String?, inputSchema: JSONValue) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }
}

public struct MCPToolsResponse: Codable, Sendable, Equatable {
    public let servers: [MCPServerSummary]
    public let tools: [MCPToolDescriptor]

    public init(servers: [MCPServerSummary], tools: [MCPToolDescriptor]) {
        self.servers = servers
        self.tools = tools
    }
}

public struct MCPStatusResponse: Codable, Sendable, Equatable {
    public let servers: [MCPServerSummary]

    public init(servers: [MCPServerSummary]) {
        self.servers = servers
    }
}

public struct MCPServerSummary: Codable, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let connected: Bool
    public let toolCount: Int
    public let lastError: String?
    public let tools: [MCPToolDescriptor]?

    public init(
        id: UUID,
        name: String,
        connected: Bool,
        toolCount: Int,
        lastError: String? = nil,
        tools: [MCPToolDescriptor]? = nil
    ) {
        self.id = id
        self.name = name
        self.connected = connected
        self.toolCount = toolCount
        self.lastError = lastError
        self.tools = tools
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        connected = try c.decode(Bool.self, forKey: .connected)
        toolCount = try c.decode(Int.self, forKey: .toolCount)
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        tools = try c.decodeIfPresent([MCPToolDescriptor].self, forKey: .tools)
    }
}

public struct MCPCallRequest: Codable, Sendable, Equatable {
    public let name: String
    public let arguments: JSONValue?

    public init(name: String, arguments: JSONValue? = nil) {
        self.name = name
        self.arguments = arguments
    }
}

public struct MCPCallResponse: Codable, Sendable, Equatable {
    public struct Content: Codable, Sendable, Equatable {
        public let type: String
        public let text: String?
        public let mimeType: String?
        public let data: String?
        public let uri: String?

        public init(
            type: String,
            text: String? = nil,
            mimeType: String? = nil,
            data: String? = nil,
            uri: String? = nil
        ) {
            self.type = type
            self.text = text
            self.mimeType = mimeType
            self.data = data
            self.uri = uri
        }
    }

    public let content: [Content]
    public let isError: Bool

    public init(content: [Content], isError: Bool) {
        self.content = content
        self.isError = isError
    }
}
