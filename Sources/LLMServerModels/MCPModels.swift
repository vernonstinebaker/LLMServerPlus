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
