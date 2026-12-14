import Foundation
import Inference
import LLMServerModels
import os

public final class ConfigBox: @unchecked Sendable {
    private let state: OSAllocatedUnfairLock<ServerConfig>

    public init(_ config: ServerConfig) {
        state = OSAllocatedUnfairLock(initialState: config)
    }

    public var config: ServerConfig {
        state.withLock { $0 }
    }

    public func update(_ newConfig: ServerConfig) {
        state.withLock { $0 = newConfig }
    }
}

public final class MCPServiceBox: @unchecked Sendable {
    private let state: OSAllocatedUnfairLock<(any MCPService)?>

    public init(_ service: (any MCPService)?) {
        state = OSAllocatedUnfairLock(initialState: service)
    }

    public var service: (any MCPService)? {
        state.withLock { $0 }
    }

    public func update(_ service: (any MCPService)?) {
        state.withLock { $0 = service }
    }
}

public enum ServerError: Error, Sendable {
    case bindFailed(String)
    case reloadFailed(String)
}

public protocol TaggedModelService: ModelService {
    var tag: String { get }
}
