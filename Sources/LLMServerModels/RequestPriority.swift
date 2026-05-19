public enum RequestPriority: Int, Sendable, Equatable, Comparable {
    case low = 0
    case normal = 1
    case high = 2

    public static func < (lhs: RequestPriority, rhs: RequestPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public init(headerValue: String) {
        switch headerValue.lowercased() {
        case "high": self = .high
        case "low": self = .low
        default: self = .normal
        }
    }

    public var openAIString: String {
        switch self {
        case .low: "low"
        case .normal: "normal"
        case .high: "high"
        }
    }
}
