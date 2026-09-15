import Foundation

public enum MenuBarViewModelError: LocalizedError, Equatable {
    case invalidPort
    case invalidProvider
    case invalidProviderKey
    case invalidMCPServer
    case mutationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPort:
            "Enter a valid port between 1 and 65535."
        case .invalidProvider:
            "Provider name and base URL are required."
        case .invalidProviderKey:
            "Provider API key is required."
        case .invalidMCPServer:
            "Complete the MCP server fields before saving."
        case let .mutationFailed(detail):
            "The server rejected the change: \(detail). Settings were restored."
        }
    }
}
