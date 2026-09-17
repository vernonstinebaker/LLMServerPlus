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
    /// Remote socket address of the client, when the connection provided one.
    public let peerAddress: String?
    /// Client `User-Agent` header, when sent.
    public let userAgent: String?
    /// Received request body size in bytes. Never the body contents.
    public let bodyBytes: Int?
    /// True when the client requested a streamed response.
    public let stream: Bool?
    /// Tool-call-shaped emissions the runtime refused to execute this request.
    public let rejectedToolCalls: Int?
    /// Tool-call-shaped emissions recovered into structured calls this request.
    public let recoveredToolCalls: Int?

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
        queueWaitMs: Double? = nil,
        peerAddress: String? = nil,
        userAgent: String? = nil,
        bodyBytes: Int? = nil,
        stream: Bool? = nil,
        rejectedToolCalls: Int? = nil,
        recoveredToolCalls: Int? = nil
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
        self.peerAddress = peerAddress
        self.userAgent = userAgent
        self.bodyBytes = bodyBytes
        self.stream = stream
        self.rejectedToolCalls = rejectedToolCalls
        self.recoveredToolCalls = recoveredToolCalls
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
