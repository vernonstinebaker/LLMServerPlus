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

    private enum CodingKeys: String, CodingKey {
        case id, name, enabled, transport, command, arguments, environment, url, headers, autoConnect, toolPrefix,
             toolCallTimeoutSeconds
    }

    /// GET /mcp/servers redaction: header and environment values are replaced
    /// with empty strings; presence is observable via `hasStoredSecret`.
    public func redacted() -> MCPServerConfig {
        MCPServerConfig(
            id: id,
            name: name,
            enabled: enabled,
            transport: transport,
            command: command,
            arguments: arguments,
            environment: environment.mapValues { $0.isEmpty ? $0 : "" },
            url: url,
            headers: headers.mapValues { $0.isEmpty ? $0 : "" },
            autoConnect: autoConnect,
            toolPrefix: toolPrefix,
            toolCallTimeoutSeconds: toolCallTimeoutSeconds
        )
    }

    /// `true` when any header or environment value would be redacted.
    public var hasStoredSecret: Bool {
        environment.values.contains { !$0.isEmpty } || headers.values.contains { !$0.isEmpty }
    }

    /// Upsert merge: empty header/environment values in `incoming` inherit the
    /// stored values from `existing` so management clients can edit
    /// configurations without round-tripping secrets.
    public func mergingSecrets(from existing: MCPServerConfig?) -> MCPServerConfig {
        guard let existing else {
            return self
        }
        var effectiveEnvironment = environment
        for (key, value) in effectiveEnvironment where value.isEmpty {
            if let stored = existing.environment[key], !stored.isEmpty {
                effectiveEnvironment[key] = stored
            }
        }
        var effectiveHeaders = headers
        for (key, value) in effectiveHeaders where value.isEmpty {
            if let stored = existing.headers[key], !stored.isEmpty {
                effectiveHeaders[key] = stored
            }
        }
        return MCPServerConfig(
            id: id,
            name: name,
            enabled: enabled,
            transport: transport,
            command: command,
            arguments: arguments,
            environment: effectiveEnvironment,
            url: url,
            headers: effectiveHeaders,
            autoConnect: autoConnect,
            toolPrefix: toolPrefix,
            toolCallTimeoutSeconds: toolCallTimeoutSeconds
        )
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
    // periphery:ignore
    public let id: UUID
    public let isConnected: Bool
    public let toolCount: Int
    public let toolNames: [String]
    public let lastError: String?

    public init(
        id: UUID,
        isConnected: Bool = false,
        toolCount: Int = 0,
        toolNames: [String] = [],
        lastError: String? = nil
    ) {
        self.id = id
        self.isConnected = isConnected
        self.toolCount = toolCount
        self.toolNames = toolNames
        self.lastError = lastError
    }
}

public struct MCPToolDescriptor: Codable, Sendable, Equatable {
    public struct Icon: Codable, Sendable, Equatable {
        public let src: String
        public let mimeType: String?
        public let sizes: [String]?
        public let theme: String?

        public init(src: String, mimeType: String? = nil, sizes: [String]? = nil, theme: String? = nil) {
            self.src = src
            self.mimeType = mimeType
            self.sizes = sizes
            self.theme = theme
        }
    }

    public struct Annotations: Codable, Sendable, Equatable {
        public let title: String?
        public let readOnlyHint: Bool?
        public let destructiveHint: Bool?
        public let idempotentHint: Bool?
        public let openWorldHint: Bool?

        public init(
            title: String? = nil,
            readOnlyHint: Bool? = nil,
            destructiveHint: Bool? = nil,
            idempotentHint: Bool? = nil,
            openWorldHint: Bool? = nil
        ) {
            self.title = title
            self.readOnlyHint = readOnlyHint
            self.destructiveHint = destructiveHint
            self.idempotentHint = idempotentHint
            self.openWorldHint = openWorldHint
        }

        public var isEmpty: Bool {
            title == nil && readOnlyHint == nil && destructiveHint == nil &&
                idempotentHint == nil && openWorldHint == nil
        }
    }

    public let name: String
    public let title: String?
    public let description: String?
    public let inputSchema: JSONValue
    public let outputSchema: JSONValue?
    public let annotations: Annotations?
    public let icons: [Icon]?
    public let meta: JSONValue?

    private enum CodingKeys: String, CodingKey {
        case name, title, description, inputSchema, outputSchema, annotations, icons
        case meta = "_meta"
    }

    public init(
        name: String,
        title: String? = nil,
        description: String?,
        inputSchema: JSONValue,
        outputSchema: JSONValue? = nil,
        annotations: Annotations? = nil,
        icons: [Icon]? = nil,
        meta: JSONValue? = nil
    ) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.outputSchema = outputSchema
        self.annotations = annotations
        self.icons = icons
        self.meta = meta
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

public struct MCPToolSearchResult: Codable, Sendable, Equatable {
    public let tool: MCPToolDescriptor
    public let serverName: String
    public let score: Double

    public init(tool: MCPToolDescriptor, serverName: String, score: Double) {
        self.tool = tool
        self.serverName = serverName
        self.score = score
    }
}

public struct MCPToolSearchResponse: Codable, Sendable, Equatable {
    public let query: String
    public let results: [MCPToolSearchResult]

    public init(query: String, results: [MCPToolSearchResult]) {
        self.query = query
        self.results = results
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
    public let structuredContent: JSONValue?
    public let meta: JSONValue?

    public struct Content: Codable, Sendable, Equatable {
        public struct Annotations: Codable, Sendable, Equatable {
            public let audience: [String]?
            public let priority: Double?
            public let lastModified: String?

            public init(audience: [String]? = nil, priority: Double? = nil, lastModified: String? = nil) {
                self.audience = audience
                self.priority = priority
                self.lastModified = lastModified
            }
        }

        public let type: String
        public let text: String?
        public let mimeType: String?
        public let data: String?
        public let uri: String?
        public let annotations: Annotations?
        public let meta: JSONValue?

        public init(
            type: String,
            text: String? = nil,
            mimeType: String? = nil,
            data: String? = nil,
            uri: String? = nil,
            annotations: Annotations? = nil,
            meta: JSONValue? = nil
        ) {
            self.type = type
            self.text = text
            self.mimeType = mimeType
            self.data = data
            self.uri = uri
            self.annotations = annotations
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case type, text, data, uri, annotations, mimeType
            case meta = "_meta"
        }
    }

    public let content: [Content]
    public let isError: Bool

    private enum CodingKeys: String, CodingKey {
        case content, isError, structuredContent
        case meta = "_meta"
    }

    public init(content: [Content], isError: Bool, structuredContent: JSONValue? = nil, meta: JSONValue? = nil) {
        self.content = content
        self.isError = isError
        self.structuredContent = structuredContent
        self.meta = meta
    }
}
