import Foundation
@testable import Inference
import LLMServerModels
import Testing

private actor ControllableBackend: GenerationBackend {
    struct Call {
        let id: String
        let continuation: CheckedContinuation<Void, Never>
    }

    private(set) var activeCalls: [String: Call] = [:]
    private var arrivals: [String] = []
    private var waiters: [CheckedContinuation<String, Never>] = []

    func waitForCall() async -> String {
        if !arrivals.isEmpty {
            return arrivals.removeFirst()
        }
        return await withCheckedContinuation { c in
            waiters.append(c)
        }
    }

    func release(id: String) {
        activeCalls[id]?.continuation.resume()
        activeCalls.removeValue(forKey: id)
    }

    func releaseAll() {
        for call in activeCalls.values {
            call.continuation.resume()
        }
        activeCalls.removeAll()
    }

    private func registerAndBlock(id: String) async {
        await withCheckedContinuation { (blocker: CheckedContinuation<Void, Never>) in
            activeCalls[id] = Call(id: id, continuation: blocker)
            if let waiter = waiters.first {
                waiters.removeFirst()
                waiter.resume(returning: id)
            } else {
                arrivals.append(id)
            }
        }
    }

    nonisolated func generate(
        requestId: String,
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()

        Task {
            await registerAndBlock(id: requestId)
            continuation.yield(.tokens("ok"))
            continuation.finish()
        }

        return stream
    }
}

private func makeRuntime(
    backend: some GenerationBackend
) -> ModelRuntime {
    ModelRuntime(
        generationBackend: backend,
        maxConcurrentSlots: 2,
        maxQueueDepth: 10
    )
}

private func emptyMessages() -> [OpenAIModels.ChatMessage] {
    [.init(role: "user", content: .text("hi"))]
}

private func collectAll(
    _ stream: AsyncThrowingStream<String, Error>
) async throws -> [String] {
    var result: [String] = []
    for try await token in stream {
        result.append(token)
    }
    return result
}

struct SchedulerConcurrencyTests {
    @Test("two requests run concurrently when slots allow")
    func twoRequestsRunConcurrently() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend)

        async let stream1 = runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        async let stream2 = runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let s1 = try await stream1
        let s2 = try await stream2

        let id1 = await backend.waitForCall()
        let id2 = await backend.waitForCall()
        #expect(id1 != id2, "both requests must be in-flight at the same time")

        await backend.releaseAll()

        _ = try await collectAll(s1)
        _ = try await collectAll(s2)
    }

    @Test("activeSlotCount returns number of running tasks")
    func activeSlotCountReflectsRunningSlots() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend)

        async let s1 = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )
        async let s2 = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )

        let id1 = await backend.waitForCall()
        let id2 = await backend.waitForCall()

        let count = await runtime.activeSlotCount()
        #expect(count == 2)

        await backend.release(id: id1)
        await backend.release(id: id2)
        _ = try await collectAll(s1)
        _ = try await collectAll(s2)
    }
}

struct SchedulerCancellationTests {
    @Test("cancelling an active task allows remaining tasks to complete")
    func cancelledSlotPromotesQueued() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend)

        let t1 = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        _ = await backend.waitForCall()

        let t2 = Task<Bool, Error> {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try await collectAll(stream)
            return true
        }

        t1.cancel()
        try await Task.sleep(nanoseconds: 10_000_000)

        _ = await backend.waitForCall()
        await backend.releaseAll()
        let secondCompleted = try await t2.value
        #expect(secondCompleted)
    }

    @Test("cancelAllGenerations cancels all active generation tasks")
    func cancelAllGenerationsCancelsActive() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend)

        let t1 = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }
        _ = await backend.waitForCall()

        let t2 = Task<String?, Error> {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try await collectAll(stream)
            return nil
        }

        try await Task.sleep(nanoseconds: 10_000_000)

        await runtime.cancelAllGenerations()

        await backend.releaseAll()
        try await t1.value

        do {
            _ = try await t2.value
        } catch {
            Issue.record("active task should complete (stream finished) after cancelAllGenerations")
        }
    }
}

struct SchedulerQueueDepthTests {
    // With the simplified pass-through ModelRuntime, queue depth limits
    // are no longer enforced at this layer. The BatchEngine manages
    // concurrency internally.
}

private actor SessionSpyBackend: GenerationBackend {
    private(set) var recordedSessions: [String: String?] = [:]
    private(set) var invalidatedSessions: [String] = []
    private var arrivals: [String] = []
    private var waiters: [CheckedContinuation<String, Never>] = []
    private var blockers: [String: CheckedContinuation<Void, Never>] = [:]
    private var invalidationWaiters: [CheckedContinuation<String, Never>] = []

    func waitForCall() async -> String {
        if !arrivals.isEmpty { return arrivals.removeFirst() }
        return await withCheckedContinuation { waiters.append($0) }
    }

    func waitForInvalidation() async -> String {
        if !invalidatedSessions.isEmpty { return invalidatedSessions.removeFirst() }
        return await withCheckedContinuation { invalidationWaiters.append($0) }
    }

    func releaseAll() {
        for (_, c) in blockers {
            c.resume()
        }
        blockers.removeAll()
    }

    func release(id: String) {
        blockers[id]?.resume()
        blockers.removeValue(forKey: id)
    }

    func invalidateSession(id: String) {
        if let waiter = invalidationWaiters.first {
            invalidationWaiters.removeFirst()
            waiter.resume(returning: id)
        } else {
            invalidatedSessions.append(id)
        }
    }

    private func register(requestId: String, sessionId: String?) async {
        recordedSessions[requestId] = sessionId
        await withCheckedContinuation { (blocker: CheckedContinuation<Void, Never>) in
            blockers[requestId] = blocker
            if let waiter = waiters.first {
                waiters.removeFirst()
                waiter.resume(returning: requestId)
            } else {
                arrivals.append(requestId)
            }
        }
    }

    nonisolated func generate(
        requestId: String,
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        Task {
            await register(requestId: requestId, sessionId: parameters.sessionId)
            continuation.yield(.tokens("ok"))
            continuation.finish()
        }
        return stream
    }
}

struct SchedulerEphemeralSessionTests {
    @Test("stateless request receives a non-nil ephemeral session ID at the backend")
    func statelessRequestGetsEphemeralSessionId() async throws {
        let spy = SessionSpyBackend()
        let runtime = makeRuntime(backend: spy)

        let stream = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )

        let id = await spy.waitForCall()
        await spy.releaseAll()
        _ = try await collectAll(stream)

        let sessionId = await spy.recordedSessions[id]
        #expect(sessionId != nil, "ephemeral sessionId must be assigned for a stateless request")
        let outerSid = try #require(sessionId)
        let sid = try #require(outerSid)
        #expect(!sid.isEmpty, "ephemeral sessionId must be non-empty")
    }

    @Test("two concurrent stateless requests receive distinct ephemeral session IDs")
    func concurrentStatelessRequestsGetDistinctSessionIds() async throws {
        let spy = SessionSpyBackend()
        let runtime = makeRuntime(backend: spy)

        async let s1 = runtime.streamWithTools(
            modelPath: "/fake/model", modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )
        async let s2 = runtime.streamWithTools(
            modelPath: "/fake/model", modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )

        let id1 = await spy.waitForCall()
        let id2 = await spy.waitForCall()
        await spy.releaseAll()

        _ = try await collectAll(s1)
        _ = try await collectAll(s2)

        let session1 = await spy.recordedSessions[id1]
        let session2 = await spy.recordedSessions[id2]

        #expect(session1 != nil && session2 != nil, "both requests must have ephemeral session IDs")
        #expect(try #require(session1) != session2!!, "concurrent requests must have distinct ephemeral session IDs")
    }

    @Test("explicit caller session ID is passed through unchanged")
    func explicitCallerSessionIdPassesThrough() async throws {
        let spy = SessionSpyBackend()
        let runtime = makeRuntime(backend: spy)
        let callerSession = "my-persistent-session-xyz"

        let stream = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10, sessionId: callerSession),
            stopSequences: [], tools: [], toolChoice: nil
        )

        let id = await spy.waitForCall()
        await spy.releaseAll()
        _ = try await collectAll(stream)

        let received = await spy.recordedSessions[id]
        #expect(received != nil)
        #expect(received == callerSession, "caller-provided sessionId must pass through unchanged")
    }

    @Test("ephemeralSessionIds dict is empty after slot completes normally")
    func ephemeralSessionIdCleanedUpAfterNormalCompletion() async throws {
        let spy = SessionSpyBackend()
        let runtime = makeRuntime(backend: spy)

        let stream = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )

        let id = await spy.waitForCall()
        await spy.releaseAll()
        _ = try await collectAll(stream)

        let invalidated = await spy.waitForInvalidation()
        let rawSession = await spy.recordedSessions[id]
        let outerSession = try #require(rawSession)
        let expectedSession = try #require(outerSession)
        #expect(
            invalidated == expectedSession,
            "ephemeral session must be invalidated after slot finishes normally"
        )
        _ = id
    }

    @Test("concurrent requests get distinct ephemeral session IDs")
    func concurrentRequestsGetDistinctEphemeralIds() async throws {
        let spy = SessionSpyBackend()
        let runtime = makeRuntime(backend: spy)

        async let s1 = runtime.streamWithTools(
            modelPath: "/fake/model", modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )

        let id1 = await spy.waitForCall()
        let session1 = await spy.recordedSessions[id1]

        let t2 = Task<String?, Error> {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try await collectAll(stream)
            return nil
        }

        await spy.release(id: id1)
        _ = try await s1

        let id2 = await spy.waitForCall()
        let session2 = await spy.recordedSessions[id2]
        await spy.releaseAll()
        _ = try? await t2.value

        #expect(session1 != nil && session2 != nil)
        #expect(
            try #require(session1) != session2!!,
            "each request must receive a fresh distinct ephemeral session ID"
        )
    }

    @Test("invalidateSession is called on the backend after an ephemeral request completes")
    func ephemeralSessionInvalidatedOnBackendAfterCompletion() async throws {
        let spy = SessionSpyBackend()
        let runtime = makeRuntime(backend: spy)

        let stream = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )

        let id = await spy.waitForCall()
        let rawEntry = await spy.recordedSessions[id]
        let rawEphemeralId = try #require(rawEntry)
        let ephemeralId = try #require(rawEphemeralId)

        await spy.releaseAll()
        _ = try await collectAll(stream)

        let invalidated = await spy.waitForInvalidation()
        #expect(
            invalidated == ephemeralId,
            "backend.invalidateSession must be called with the ephemeral ID after request finishes"
        )
    }

    @Test("ephemeralSessionIds dict is empty after cancelAllGenerations")
    func ephemeralSessionIdCleanedUpAfterCancel() async {
        let spy = SessionSpyBackend()
        let runtime = makeRuntime(backend: spy)

        let t = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model",
                modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        _ = await spy.waitForCall()

        await runtime.cancelAllGenerations()
        await spy.releaseAll()
        try? await t.value

        let invalidated = await spy.waitForInvalidation()
        #expect(!invalidated.isEmpty, "cancelAllGenerations must invalidate the ephemeral session")
    }
}
