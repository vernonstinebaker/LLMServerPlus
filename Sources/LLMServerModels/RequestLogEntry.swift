import Foundation

public struct RequestLogEntry: Codable, Sendable, Identifiable {
    public let id: String
    public let timestamp: Date
    public let method: String
    public let path: String
    public let statusCode: Int
    public let durationMs: Double

    public init(id: String = UUID().uuidString, timestamp: Date = Date(), method: String, path: String, statusCode: Int, durationMs: Double) {
        self.id = id
        self.timestamp = timestamp
        self.method = method
        self.path = path
        self.statusCode = statusCode
        self.durationMs = durationMs
    }
}

public struct RequestLogResponse: Codable, Sendable {
    public let entries: [RequestLogEntry]

    public init(entries: [RequestLogEntry]) {
        self.entries = entries
    }
}
