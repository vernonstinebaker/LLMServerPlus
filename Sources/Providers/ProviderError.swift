public enum ProviderError: Error, Sendable, CustomStringConvertible {
    case notImplemented
    case requestFailed(String)

    public var description: String {
        switch self {
        case .notImplemented: return "Provider not yet implemented"
        case .requestFailed(let msg): return "Request failed: \(msg)"
        }
    }
}
