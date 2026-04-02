import Foundation

public enum MenuBarViewModelError: LocalizedError {
    case invalidPort
    case invalidProvider
    case invalidProviderKey
    case invalidMCPServer

    public var errorDescription: String? {
        switch self {
        case .invalidPort:
            return "Enter a valid port between 1 and 65535."
        case .invalidProvider:
            return "Provider name and base URL are required."
        case .invalidProviderKey:
            return "Provider API key is required."
        case .invalidMCPServer:
            return "Complete the MCP server fields before saving."
        }
    }
}
