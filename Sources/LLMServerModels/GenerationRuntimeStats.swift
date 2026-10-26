import Foundation

public struct GenerationRuntimeStats: Codable, Sendable, Equatable {
    public let decodeTokensPerSecond: Double?
    public let promptTokensPerSecond: Double?
    public let generateTimeSeconds: Double?
    public let promptTimeSeconds: Double?
    public let proposedDraftTokens: Int?
    public let acceptedDraftTokens: Int?
    public let acceptanceRate: Double?
    public let meanAcceptedPerRound: Double?
    public let roundCount: Int?
    public let blockSize: Int?
    public let cachedPromptTokens: Int?
    public let evictedTokens: Int?
    public let reasoningTokens: Int?
    public let answerTokens: Int?

    public init(
        decodeTokensPerSecond: Double? = nil,
        promptTokensPerSecond: Double? = nil,
        generateTimeSeconds: Double? = nil,
        promptTimeSeconds: Double? = nil,
        proposedDraftTokens: Int? = nil,
        acceptedDraftTokens: Int? = nil,
        acceptanceRate: Double? = nil,
        meanAcceptedPerRound: Double? = nil,
        roundCount: Int? = nil,
        blockSize: Int? = nil,
        cachedPromptTokens: Int? = nil,
        evictedTokens: Int? = nil,
        reasoningTokens: Int? = nil,
        answerTokens: Int? = nil
    ) {
        self.decodeTokensPerSecond = decodeTokensPerSecond
        self.promptTokensPerSecond = promptTokensPerSecond
        self.generateTimeSeconds = generateTimeSeconds
        self.promptTimeSeconds = promptTimeSeconds
        self.proposedDraftTokens = proposedDraftTokens
        self.acceptedDraftTokens = acceptedDraftTokens
        self.acceptanceRate = acceptanceRate
        self.meanAcceptedPerRound = meanAcceptedPerRound
        self.roundCount = roundCount
        self.blockSize = blockSize
        self.cachedPromptTokens = cachedPromptTokens
        self.evictedTokens = evictedTokens
        self.reasoningTokens = reasoningTokens
        self.answerTokens = answerTokens
    }

    public func withBlockSize(_ blockSize: Int?) -> GenerationRuntimeStats {
        GenerationRuntimeStats(
            decodeTokensPerSecond: decodeTokensPerSecond,
            promptTokensPerSecond: promptTokensPerSecond,
            generateTimeSeconds: generateTimeSeconds,
            promptTimeSeconds: promptTimeSeconds,
            proposedDraftTokens: proposedDraftTokens,
            acceptedDraftTokens: acceptedDraftTokens,
            acceptanceRate: acceptanceRate,
            meanAcceptedPerRound: meanAcceptedPerRound,
            roundCount: roundCount,
            blockSize: self.blockSize ?? blockSize,
            cachedPromptTokens: cachedPromptTokens,
            evictedTokens: evictedTokens,
            reasoningTokens: reasoningTokens,
            answerTokens: answerTokens
        )
    }
}
