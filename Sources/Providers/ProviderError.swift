public enum ProviderError: Error, Sendable, CustomStringConvertible {
    case notImplemented
    case missingAPIKey(String)
    case requestFailed(String)
    case invalidResponse(String)

    public var description: String {
        switch self {
        case .notImplemented: return "Provider not yet implemented"
        case .missingAPIKey(let name): return "Missing API key for \(name)"
        case .requestFailed(let msg): return "Request failed: \(msg)"
        case .invalidResponse(let msg): return "Invalid response: \(msg)"
        }
    }
}
