public enum ProviderError: Error, Sendable, CustomStringConvertible {
    case notImplemented
    case requestFailed(String)

    public var description: String {
        switch self {
        case .notImplemented: "Provider not yet implemented"
        case let .requestFailed(msg): "Request failed: \(msg)"
        }
    }
}
