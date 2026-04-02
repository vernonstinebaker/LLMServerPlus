import Foundation
import LLMServerModels

public enum ServiceIndicatorState: Equatable, Sendable {
    case unknown
    case healthy
    case degraded
    case unhealthy
    case unavailable

    public var label: String {
        switch self {
        case .unknown: return "Checking"
        case .healthy: return "Healthy"
        case .degraded: return "Degraded"
        case .unhealthy: return "Issue"
        case .unavailable: return "Not Configured"
        }
    }
}

public struct ProviderDiagnostic: Equatable, Sendable {
    public let name: String
    public let baseURL: String
    public let state: ServiceIndicatorState

    public init(name: String, baseURL: String, state: ServiceIndicatorState) {
        self.name = name
        self.baseURL = baseURL
        self.state = state
    }
}

public struct MCPServerDiagnostic: Equatable, Sendable {
    public let name: String
    public let connected: Bool
    public let toolCount: Int
    public let lastError: String?
    public let tools: [MCPToolDescriptor]

    public init(name: String, connected: Bool, toolCount: Int, lastError: String?, tools: [MCPToolDescriptor] = []) {
        self.name = name
        self.connected = connected
        self.toolCount = toolCount
        self.lastError = lastError
        self.tools = tools
    }
}

public struct RuntimeDiagnostics: Equatable, Sendable {
    public let endpointReachable: Bool
    public let providerState: ServiceIndicatorState
    public let mcpState: ServiceIndicatorState
    public let providerDetails: [ProviderDiagnostic]
    public let mcpDetails: [MCPServerDiagnostic]

    public init(
        endpointReachable: Bool = false,
        providerState: ServiceIndicatorState = .unavailable,
        mcpState: ServiceIndicatorState = .unavailable,
        providerDetails: [ProviderDiagnostic] = [],
        mcpDetails: [MCPServerDiagnostic] = []
    ) {
        self.endpointReachable = endpointReachable
        self.providerState = providerState
        self.mcpState = mcpState
        self.providerDetails = providerDetails
        self.mcpDetails = mcpDetails
    }
}
