import Foundation

actor DirectGenerationGate {
    private var holder: UUID?
    private var waiters: [(token: UUID, continuation: CheckedContinuation<Void, Error>)] = []

    func acquire() async throws -> UUID {
        try Task.checkCancellation()
        let token = UUID()
        if holder == nil {
            holder = token
            return token
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                enqueueWaiter(token: token, continuation: continuation)
            }
        } onCancel: {
            Task { await self.cancelWaiter(token: token) }
        }
        if Task.isCancelled {
            release(token: token)
            throw CancellationError()
        }
        return token
    }

    func release(token: UUID) {
        guard holder == token else { return }
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            holder = next.token
            next.continuation.resume()
        } else {
            holder = nil
        }
    }

    private func enqueueWaiter(token: UUID, continuation: CheckedContinuation<Void, Error>) {
        if Task.isCancelled {
            continuation.resume(throwing: CancellationError())
            return
        }
        if holder == nil {
            holder = token
            continuation.resume()
            return
        }
        waiters.append((token, continuation))
    }

    private func cancelWaiter(token: UUID) {
        guard let index = waiters.firstIndex(where: { $0.token == token }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
    }
}
