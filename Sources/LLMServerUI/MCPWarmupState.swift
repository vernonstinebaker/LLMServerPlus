import Foundation
import LLMServerModels

enum MCPWarmupState: Equatable {
    case unwarmed(generation: Int)
    case warming(generation: Int)
    case warmed(generation: Int)

    var generation: Int {
        switch self {
        case let .unwarmed(generation), let .warming(generation), let .warmed(generation):
            generation
        }
    }

    var shouldSkipNonForcedRefresh: Bool {
        switch self {
        case .warming:
            true
        case .unwarmed, .warmed:
            false
        }
    }

    var shouldConnectOnNonForcedRefresh: Bool {
        switch self {
        case .warmed:
            false
        case .unwarmed, .warming:
            true
        }
    }

    func nextGeneration() -> Int {
        generation + 1
    }
}

public struct MCPServerDraft: Sendable {
    public let editingName: String?
    public let name: String
    public let transport: MCPServerConfig.Transport
    public let command: String
    public let arguments: [String]
    public let url: String
    public let toolPrefix: String
    public let environment: [String: String]
    public let headers: [String: String]
    public let enabled: Bool

    public init(
        editingName: String? = nil,
        name: String,
        transport: MCPServerConfig.Transport,
        command: String = "",
        arguments: [String] = [],
        url: String = "",
        toolPrefix: String = "",
        environment: [String: String] = [:],
        headers: [String: String] = [:],
        enabled: Bool = true
    ) {
        self.editingName = editingName
        self.name = name
        self.transport = transport
        self.command = command
        self.arguments = arguments
        self.url = url
        self.toolPrefix = toolPrefix
        self.environment = environment
        self.headers = headers
        self.enabled = enabled
    }
}
