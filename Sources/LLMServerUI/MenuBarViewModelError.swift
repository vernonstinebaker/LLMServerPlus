import Foundation

public enum MenuBarViewModelError: LocalizedError {
    case invalidPort
    case invalidProvider
    case invalidProviderKey
    case invalidMCPServer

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
        }
    }
}
