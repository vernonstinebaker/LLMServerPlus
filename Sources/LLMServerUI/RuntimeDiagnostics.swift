import Foundation
import LLMServerModels

public struct ModelCounts: Equatable, Sendable {
    public let local: Int
    public let remote: Int

    public init(local: Int, remote: Int) {
        self.local = local
        self.remote = remote
    }
}

public enum ServiceIndicatorState: Equatable, Sendable {
    case unknown
    case healthy
    case degraded
    case unhealthy
    case unavailable

    public var label: String {
        switch self {
        case .unknown: "Checking"
        case .healthy: "Healthy"
        case .degraded: "Degraded"
        case .unhealthy: "Issue"
        case .unavailable: "Not Configured"
        }
    }
}

public struct ProviderDiagnostic: Equatable, Sendable {
    public let name: String
    public let state: ServiceIndicatorState

    public init(name: String, state: ServiceIndicatorState) {
        self.name = name
        self.state = state
    }
}

public struct MCPServerDiagnostic: Equatable, Sendable {
    public let name: String
    public let connected: Bool
    public let toolCount: Int
    public let tools: [MCPToolDescriptor]
    public let lastError: String?

    public init(
        name: String,
        connected: Bool,
        toolCount: Int,
        tools: [MCPToolDescriptor] = [],
        lastError: String? = nil
    ) {
        self.name = name
        self.connected = connected
        self.toolCount = toolCount
        self.tools = tools
        self.lastError = lastError
    }

    public init(summary: MCPServerSummary) {
        self.init(
            name: summary.name,
            connected: summary.connected,
            toolCount: summary.toolCount,
            tools: summary.tools ?? [],
            lastError: summary.lastError
        )
    }
}

public enum MCPDiagnosticsAggregation {
    public static func aggregateState(_ diagnostics: [MCPServerDiagnostic]) -> ServiceIndicatorState {
        if diagnostics.isEmpty {
            return .unavailable
        }
        if diagnostics.allSatisfy(\.connected) {
            return .healthy
        }
        if diagnostics.contains(where: \.connected) {
            return .degraded
        }
        if diagnostics.contains(where: { !$0.connected && $0.lastError != nil }) {
            return .unhealthy
        }
        return .unknown
    }

    public static func mergePreservingTools(
        previous: [MCPServerDiagnostic],
        incoming: [MCPServerDiagnostic]
    ) -> [MCPServerDiagnostic] {
        let previousByName = Dictionary(uniqueKeysWithValues: previous.map { ($0.name, $0) })
        return incoming.map { next in
            if !next.tools.isEmpty {
                return next
            }
            guard
                next.toolCount > 0,
                let prior = previousByName[next.name],
                !prior.tools.isEmpty,
                next.toolCount == prior.toolCount || next.toolCount == prior.tools.count else
            {
                return next
            }
            return MCPServerDiagnostic(
                name: next.name,
                connected: next.connected,
                toolCount: next.toolCount,
                tools: prior.tools,
                lastError: next.lastError
            )
        }
    }
}

public struct RuntimeDiagnostics: Equatable, Sendable {
    public let endpointReachable: Bool
    public let providerState: ServiceIndicatorState
    public let mcpState: ServiceIndicatorState
    public let providerDetails: [ProviderDiagnostic]
    public let mcpDetails: [MCPServerDiagnostic]
    public let cacheStats: PrefixCacheStats
    public let localRuntime: LocalRuntimeDiagnostics?
    public let memory: MemoryDiagnostics?
    public let models: ModelsDiagnostics?
    public let benchmarks: BenchmarkDiagnostics

    public init(
        endpointReachable: Bool = false,
        providerState: ServiceIndicatorState = .unavailable,
        mcpState: ServiceIndicatorState = .unavailable,
        providerDetails: [ProviderDiagnostic] = [],
        mcpDetails: [MCPServerDiagnostic] = [],
        cacheStats: PrefixCacheStats = PrefixCacheStats(),
        localRuntime: LocalRuntimeDiagnostics? = nil,
        memory: MemoryDiagnostics? = nil,
        models: ModelsDiagnostics? = nil,
        benchmarks: BenchmarkDiagnostics = .noResult
    ) {
        self.endpointReachable = endpointReachable
        self.providerState = providerState
        self.mcpState = mcpState
        self.providerDetails = providerDetails
        self.mcpDetails = mcpDetails
        self.cacheStats = cacheStats
        self.localRuntime = localRuntime
        self.memory = memory
        self.models = models
        self.benchmarks = benchmarks
    }
}
