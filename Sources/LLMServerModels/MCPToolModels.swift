import Foundation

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
