import Foundation
import LLMServerModels

extension MLXService {
    struct StreamMetricsState {
        let id: UUID
        let model: String
        let startedAt: Date
        var promptTokens = 0
        var completionTokens = 0
        var cachedTokens = 0
        var sawUsage = false
        var stats: GenerationRuntimeStats?
    }

    func runMeasuredCompletion(_ request: GenerationRequest, model: String) async throws -> UsageResult {
        let metricsID = UUID()
        await metricsCollector.beginRequest(id: metricsID, model: model)
        let result: UsageResult
        do {
            result = try await runtime.respondWithToolsAndUsage(request)
        } catch is CancellationError {
            await metricsCollector.abortRequest(id: metricsID, model: model, cancelled: true)
            throw CancellationError()
        } catch {
            await metricsCollector.abortRequest(id: metricsID, model: model, cancelled: false)
            throw error
        }
        if let stats = result.generationStats {
            await speculativeDiagnostics.recordGenerationStats(stats)
        }
        await metricsCollector.completeRequest(CompletionMetricsRecord(
            id: metricsID,
            model: model,
            promptTokens: result.promptTokens,
            cachedPromptTokens: result.cachedTokens,
            completionTokens: result.completionTokens,
            status: .ok,
            stats: result.generationStats
        ))
        return result
    }

    func observeStreamEvent(_ event: ModelRuntimeEvent, state: inout StreamMetricsState) async {
        switch event {
        case .tokens, .reasoning, .toolInvocation:
            await metricsCollector.recordStreamChunk(id: state.id)
        case let .usage(promptTokens, completionTokens, cachedTokens, _):
            state.promptTokens = promptTokens
            state.completionTokens = completionTokens
            state.cachedTokens = cachedTokens
            state.sawUsage = true
        case let .generationStats(stats):
            state.stats = stats
            await speculativeDiagnostics.recordGenerationStats(stats)
        case .scheduling, .finish, .rejectedToolCall, .tokenLogprobs:
            break
        }
    }

    func finalizeStreamMetrics(_ state: StreamMetricsState, status: RequestOutcomeStatus) async {
        if state.sawUsage {
            await metricsCollector.completeRequest(CompletionMetricsRecord(
                id: state.id,
                model: state.model,
                promptTokens: state.promptTokens,
                cachedPromptTokens: state.cachedTokens,
                completionTokens: state.completionTokens,
                status: status,
                stats: state.stats
            ))
        } else {
            await metricsCollector.abortRequest(
                id: state.id,
                model: state.model,
                cancelled: status == .cancelled
            )
        }
    }
}
