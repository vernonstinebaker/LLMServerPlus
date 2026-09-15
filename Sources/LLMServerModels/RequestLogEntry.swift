import Foundation

public struct RequestLogEntry: Codable, Sendable, Identifiable {
    public let id: String
    public let timestamp: Date
    public let method: String
    public let path: String
    public let statusCode: Int
    public let durationMs: Double
    public let model: String?
    public let promptTokens: Int?
    public let completionTokens: Int?
    public let tokensPerSecond: Double?
    public let finishReason: String?
    public let queueWaitMs: Double?

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        method: String,
        path: String,
        statusCode: Int,
        durationMs: Double,
        model: String? = nil,
        promptTokens: Int? = nil,
        completionTokens: Int? = nil,
        tokensPerSecond: Double? = nil,
        finishReason: String? = nil,
        queueWaitMs: Double? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.method = method
        self.path = path
        self.statusCode = statusCode
        self.durationMs = durationMs
        self.model = model
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.tokensPerSecond = tokensPerSecond
        self.finishReason = finishReason
        self.queueWaitMs = queueWaitMs
    }
}

public struct RequestLogResponse: Codable, Sendable {
    public static let defaultPageSize = 100
    public static let maximumPageSize = 500

    public let entries: [RequestLogEntry]
    public let nextCursor: String?

    public init(entries: [RequestLogEntry], nextCursor: String? = nil) {
        self.entries = entries
        self.nextCursor = nextCursor
    }
}
