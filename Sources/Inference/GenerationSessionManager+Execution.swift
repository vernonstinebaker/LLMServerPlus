import Foundation
import LLMServerModels

extension GenerationSessionManager {
    func scheduleGeneration(_ request: GenerationRequest) async throws
        -> AsyncThrowingStream<ModelRuntimeEvent, Error>
    {
        if Task.isCancelled {
            throw CancellationError()
        }

        let requestId = UUID().uuidString
        let effectiveRequest = request.with(generation: resolveParameters(request.generation, requestId: requestId))
        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()

        continuation.onTermination = { @Sendable _ in
            Task {
                await self.cancelRequest(requestId: requestId)
            }
        }

        if activeTasks.count < maxConcurrentSlots {
            startGeneration(
                requestId: requestId,
                request: effectiveRequest,
                queueWaitMs: 0,
                continuation: continuation
            )
        } else {
            guard pendingRequests.count < maxQueueDepth else {
                ephemeralSessionIds.removeValue(forKey: requestId)
                continuation.finish(throwing: SchedulerError.queueFull)
                throw SchedulerError.queueFull
            }
            enqueuePendingRequest(PendingRequest(
                requestId: requestId,
                request: effectiveRequest,
                enqueuedAt: Date(),
                continuation: continuation
            ))
        }

        return stream
    }

    private func cleanupGeneration(requestId: String) async {
        activeTasks.removeValue(forKey: requestId)
        ephemeralSessionIds.removeValue(forKey: requestId)
        startPendingRequestsIfCapacityAllows()
    }

    private func startGeneration(
        requestId: String,
        request: GenerationRequest,
        queueWaitMs: Double,
        continuation: AsyncThrowingStream<ModelRuntimeEvent, Error>.Continuation
    ) {
        let backend = generationBackend
        let task = Task {
            await withTaskCancellationHandler {
                if case .terminated = continuation.yield(.scheduling(queueWaitMs: queueWaitMs)) {
                    return
                }
                let iterator = backend.generate(requestId: requestId, request: request)
                do {
                    for try await event in iterator {
                        try Task.checkCancellation()
                        if case .terminated = continuation.yield(event) {
                            throw CancellationError()
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            } onCancel: {
                continuation.finish()
            }
            await self.cleanupGeneration(requestId: requestId)
        }
        activeTasks[requestId] = task
    }

    private func cancelRequest(requestId: String) async {
        if let index = pendingRequests.firstIndex(where: { $0.requestId == requestId }) {
            let pending = pendingRequests.remove(at: index)
            pending.continuation.finish()
            ephemeralSessionIds.removeValue(forKey: requestId)
            return
        }
        activeTasks[requestId]?.cancel()
    }

    private func startPendingRequestsIfCapacityAllows() {
        while activeTasks.count < maxConcurrentSlots, !pendingRequests.isEmpty {
            let pending = pendingRequests.removeFirst()
            let queueWaitMs = Date().timeIntervalSince(pending.enqueuedAt) * 1000
            if let limit = maxQueueWaitMs, queueWaitMs > limit {
                pending.continuation.finish(throwing: SchedulerError.queueWaitExceeded(
                    waitMs: queueWaitMs,
                    limitMs: limit
                ))
                continue
            }
            startGeneration(
                requestId: pending.requestId,
                request: pending.request,
                queueWaitMs: queueWaitMs,
                continuation: pending.continuation
            )
        }
    }

    private func enqueuePendingRequest(_ pending: PendingRequest) {
        let priority = pending.request.generation.priority
        if let insertionIndex = pendingRequests.firstIndex(where: { $0.request.generation.priority < priority }) {
            pendingRequests.insert(pending, at: insertionIndex)
        } else {
            pendingRequests.append(pending)
        }
    }

    private func resolveParameters(
        _ parameters: GenerationParameters,
        requestId: String
    ) -> GenerationParameters {
        guard parameters.sessionId == nil else { return parameters }
        let ephemeralId = UUID().uuidString
        ephemeralSessionIds[requestId] = ephemeralId
        return parameters.with(sessionId: .some(ephemeralId))
    }
}
