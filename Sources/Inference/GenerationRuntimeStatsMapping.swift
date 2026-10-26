import LLMServerModels
import MLXLMCommon

extension GenerationRuntimeStats {
    init(info: GenerateCompletionInfo, blockSize: Int? = nil) {
        let telemetry = info.speculativeDecodingTelemetry
        let proposed = info.proposedDraftTokens ?? telemetry?.draftTokenCount
        let accepted = info.acceptedDraftTokens ?? telemetry?.acceptedDraftTokenCount
        let acceptanceRate: Double? = if let telemetry, telemetry.draftTokenCount > 0 {
            telemetry.acceptanceRate
        } else if let proposed, proposed > 0, let accepted {
            Double(accepted) / Double(proposed)
        } else {
            nil
        }
        let meanAccepted: Double? = if let telemetry, telemetry.roundCount > 0 {
            telemetry.meanAcceptedDraftTokensPerRound
        } else {
            nil
        }
        self.init(
            decodeTokensPerSecond: info.generateTime > 0 ? info.tokensPerSecond : nil,
            promptTokensPerSecond: info.promptTime > 0 ? info.promptTokensPerSecond : nil,
            generateTimeSeconds: info.generateTime,
            promptTimeSeconds: info.promptTime,
            proposedDraftTokens: proposed,
            acceptedDraftTokens: accepted,
            acceptanceRate: acceptanceRate,
            meanAcceptedPerRound: meanAccepted,
            roundCount: telemetry?.roundCount,
            blockSize: blockSize,
            cachedPromptTokens: info.cachedPromptTokenCount,
            evictedTokens: info.evictedTokenCount,
            reasoningTokens: info.reasoningTokenCount,
            answerTokens: info.answerTokenCount
        )
    }
}
