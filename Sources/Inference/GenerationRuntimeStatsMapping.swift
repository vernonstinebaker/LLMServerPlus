import LLMServerModels
import MLXLMCommon

extension GenerationRuntimeStats {
    init(info: GenerateCompletionInfo, blockSize: Int? = nil) {
        self.init(
            decodeTokensPerSecond: info.generateTime > 0 ? info.tokensPerSecond : nil,
            promptTokensPerSecond: info.promptTime > 0 ? info.promptTokensPerSecond : nil,
            generateTimeSeconds: info.generateTime,
            promptTimeSeconds: info.promptTime,
            proposedDraftTokens: nil,
            acceptedDraftTokens: nil,
            acceptanceRate: nil,
            meanAcceptedPerRound: nil,
            roundCount: nil,
            blockSize: blockSize
        )
    }
}
