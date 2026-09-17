import Inference
import NIOHTTP1

/// Maps admission-policy rejections onto typed HTTP outcomes.
extension SchedulerError {
    var admissionStatus: HTTPResponseStatus? {
        switch self {
        case .promptTooLong:
            .payloadTooLarge
        case .queueWaitExceeded:
            .tooManyRequests
        case .exceedsResidencyBudget:
            .serviceUnavailable
        case .queueFull:
            nil
        }
    }

    var admissionMessage: String? {
        switch self {
        case let .promptTooLong(tokenCount, limit):
            "prompt has \(tokenCount) tokens but the configured maxPromptTokens limit is \(limit); compact the conversation or raise the limit"
        case let .queueWaitExceeded(waitMs, limitMs):
            "request waited \(Int(waitMs)) ms in the queue, exceeding maxQueueWaitMs (\(Int(limitMs)) ms); retry later"
        case let .exceedsResidencyBudget(modelBytes, budgetBytes):
            "model weights (\(modelBytes / 1_048_576) MB) exceed the residency budget (\(budgetBytes / 1_048_576) MB) and cannot reside without swapping; unload another model or raise localWiredLimitMB"
        case .queueFull:
            nil
        }
    }
}
