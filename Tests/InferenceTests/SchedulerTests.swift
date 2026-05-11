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
    backend: some GenerationBackend,
    maxConcurrentSlots: Int = 2,
    maxQueueDepth: Int = 10
) -> ModelRuntime {
    ModelRuntime(
        generationBackend: backend,
        maxConcurrentSlots: maxConcurrentSlots,
        maxQueueDepth: maxQueueDepth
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

private func waitForQueueDepth(_ runtime: ModelRuntime, depth: Int) async {
    for _ in 0 ..< 200 {
        if await runtime.pendingQueueDepth() >= depth { return }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
}

struct SchedulerConcurrencyTests {
    @Test("two requests run concurrently when slots allow")
    func twoRequestsRunConcurrently() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 2)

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

    @Test("third request waits when all slots are occupied")
    func thirdRequestQueuesWhenSlotsFull() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 2)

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

        _ = await backend.waitForCall()
        _ = await backend.waitForCall()

        let activeCount = await backend.activeCalls.count
        #expect(activeCount == 2, "exactly two calls should be active")

        let thirdTask = Task<Bool, Error> {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try await collectAll(stream)
            return true
        }

        try await Task.sleep(nanoseconds: 10_000_000) // 10 ms
        #expect(await backend.activeCalls.count == 2, "third request must not start while slots are full")

        let ids = await backend.activeCalls.keys
        try await backend.release(id: #require(ids.first))

        _ = await backend.waitForCall()
        await backend.releaseAll()

        _ = try await thirdTask.value
        _ = try await s1
        _ = try await s2
    }

    @Test("completing a slot promotes the next queued request")
    func completingSlotPromotesQueued() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 1)

        async let s1 = runtime.streamWithTools(
            modelPath: "/fake/model", modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )

        let id1 = await backend.waitForCall()
        #expect(await backend.activeCalls.count == 1)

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

        try await Task.sleep(nanoseconds: 10_000_000)
        #expect(await backend.activeCalls.count == 1, "second must still be queued")

        await backend.release(id: id1)
        _ = try await s1

        _ = await backend.waitForCall()
        await backend.releaseAll()
        let secondConsumed = try await t2.value
        #expect(secondConsumed)
    }
}

struct SchedulerCancellationTests {
    @Test("cancelling a slot frees it for the next queued request")
    func cancelledSlotPromotesQueued() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 1)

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

    @Test("cancelAllGenerations cancels active slots and drains pending queue")
    func cancelAllGenerationsDrainsBoth() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 1)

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

        let t2 = Task<Void, Error> {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try await collectAll(stream)
        }

        try await Task.sleep(nanoseconds: 30_000_000)

        await runtime.cancelAllGenerations()

        await backend.releaseAll()
        try await t1.value

        do {
            try await t2.value
            Issue.record("queued request must not complete normally")
        } catch {}
    }

    @Test("cancelling a queued request removes it from pendingQueueDepth")
    func cancellingQueuedRequestShrinksPendingDepth() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 1, maxQueueDepth: 5)

        let activeTask = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }
        _ = await backend.waitForCall()

        let queuedTask = Task<Void, Error> {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try await collectAll(stream)
        }

        await waitForQueueDepth(runtime, depth: 1)
        #expect(await runtime.pendingQueueDepth() == 1)

        queuedTask.cancel()

        for _ in 0 ..< 200 {
            if await runtime.pendingQueueDepth() == 0 { break }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }

        #expect(await runtime.pendingQueueDepth() == 0)

        do {
            try await queuedTask.value
            Issue.record("cancelled queued request must not complete normally")
        } catch is CancellationError {
        } catch {
            Issue.record("expected CancellationError, got \(error)")
        }

        await backend.releaseAll()
        try await activeTask.value
    }
}

struct SchedulerQueueDepthTests {
    @Test("request beyond maxQueueDepth is rejected with SchedulerError.queueFull")
    func requestBeyondQueueDepthIsRejected() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 1, maxQueueDepth: 1)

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

        let t2 = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }
        try await Task.sleep(nanoseconds: 30_000_000)

        var thrownError: Error?
        do {
            _ = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
        } catch {
            thrownError = error
        }

        #expect(thrownError is SchedulerError, "expected SchedulerError.queueFull")
        if case .queueFull = thrownError as? SchedulerError { } else {
            Issue.record("wrong error type: \(String(describing: thrownError))")
        }

        await backend.releaseAll()
        _ = await backend.waitForCall()
        await backend.releaseAll()
        try? await t1.value
        try? await t2.value
    }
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
        let runtime = makeRuntime(backend: spy, maxConcurrentSlots: 1)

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
        let runtime = makeRuntime(backend: spy, maxConcurrentSlots: 2)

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
        let runtime = makeRuntime(backend: spy, maxConcurrentSlots: 1)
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
        let runtime = makeRuntime(backend: spy, maxConcurrentSlots: 1)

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

    @Test("ephemeralSessionIds dict is empty after cancelAllGenerations")
    func ephemeralSessionIdCleanedUpAfterCancel() async {
        let spy = SessionSpyBackend()
        let runtime = makeRuntime(backend: spy, maxConcurrentSlots: 1)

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

    @Test("promoted queued request gets a distinct ephemeral ID from the first slot")
    func promotedRequestGetsDistinctEphemeralId() async throws {
        let spy = SessionSpyBackend()
        let runtime = makeRuntime(backend: spy, maxConcurrentSlots: 1)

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
            "promoted request must receive a fresh distinct ephemeral session ID"
        )
    }

    @Test("invalidateSession is called on the backend after an ephemeral slot completes")
    func ephemeralSessionInvalidatedOnBackendAfterCompletion() async throws {
        let spy = SessionSpyBackend()
        let runtime = makeRuntime(backend: spy, maxConcurrentSlots: 1)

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
            "backend.invalidateSession must be called with the ephemeral ID after slot finishes"
        )
    }
}

struct SchedulerSlotCountTests {
    @Test("maxConcurrentSlots from memory headroom is at least 1")
    func slotCountAtLeastOne() {
        let count = GenerationScheduler.maxSlots(headroomBytes: 0)
        #expect(count >= 1)
    }

    @Test("larger headroom gives more slots")
    func largerHeadroomGivesMoreSlots() {
        let small = GenerationScheduler.maxSlots(headroomBytes: 4 * 1024 * 1024 * 1024)
        let large = GenerationScheduler.maxSlots(headroomBytes: 32 * 1024 * 1024 * 1024)
        #expect(large >= small)
    }

    @Test("slot count is capped at a reasonable maximum")
    func slotCountCapped() {
        let count = GenerationScheduler.maxSlots(headroomBytes: Int.max)
        #expect(count <= 16)
    }
}

private actor PriorityTrackingBackend: GenerationBackend {
    struct Call {
        let id: String
        let priority: RequestPriority
        let continuation: CheckedContinuation<Void, Never>
    }

    private(set) var activeCalls: [String: Call] = [:]
    private var arrivals: [(id: String, priority: RequestPriority)] = []
    private var waiters: [CheckedContinuation<(id: String, priority: RequestPriority), Never>] = []

    func waitForCall() async -> (id: String, priority: RequestPriority) {
        if !arrivals.isEmpty { return arrivals.removeFirst() }
        return await withCheckedContinuation { waiters.append($0) }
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

    private func registerAndBlock(id: String, priority: RequestPriority) async {
        await withCheckedContinuation { (blocker: CheckedContinuation<Void, Never>) in
            activeCalls[id] = Call(id: id, priority: priority, continuation: blocker)
            let arrival = (id: id, priority: priority)
            if let waiter = waiters.first {
                waiters.removeFirst()
                waiter.resume(returning: arrival)
            } else {
                arrivals.append(arrival)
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
        let priority = parameters.priority
        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        Task {
            await registerAndBlock(id: requestId, priority: priority)
            continuation.yield(.tokens("ok"))
            continuation.finish()
        }
        return stream
    }
}

struct SchedulerPriorityTests {
    @Test("RequestPriority.high has higher sort order than normal and low")
    func priorityOrdering() {
        #expect(RequestPriority.high > RequestPriority.normal)
        #expect(RequestPriority.normal > RequestPriority.low)
        #expect(RequestPriority.high > RequestPriority.low)
    }

    @Test("GenerationParameters carries priority field")
    func generationParametersHasPriority() {
        let params = GenerationParameters(temperature: nil, maxTokens: 10, priority: .high)
        #expect(params.priority == .high)
    }

    @Test("GenerationParameters priority defaults to normal")
    func generationParametersDefaultPriority() {
        let params = GenerationParameters(temperature: nil, maxTokens: 10)
        #expect(params.priority == .normal)
    }

    @Test("high-priority request jumps ahead of queued normal-priority requests")
    func highPriorityJumpsQueue() async throws {
        let backend = PriorityTrackingBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 1, maxQueueDepth: 5)

        async let s1 = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10, priority: .normal),
            stopSequences: [], tools: [], toolChoice: nil
        )
        let first = await backend.waitForCall()
        #expect(first.priority == .normal)

        async let sNormal = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10, priority: .normal),
            stopSequences: [], tools: [], toolChoice: nil
        )
        async let sHigh = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10, priority: .high),
            stopSequences: [], tools: [], toolChoice: nil
        )

        await waitForQueueDepth(runtime, depth: 2)

        await backend.release(id: first.id)
        _ = try await collectAll(s1)

        let second = await backend.waitForCall()
        #expect(second.priority == .high, "high-priority request should be dispatched before normal")
        await backend.release(id: second.id)
        _ = try await collectAll(sHigh)

        let third = await backend.waitForCall()
        await backend.release(id: third.id)
        _ = try await collectAll(sNormal)
    }

    @Test("low-priority request stays behind normal-priority requests in queue")
    func lowPriorityStaysBehindNormal() async throws {
        let backend = PriorityTrackingBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 1, maxQueueDepth: 5)

        async let s1 = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10, priority: .normal),
            stopSequences: [], tools: [], toolChoice: nil
        )
        let first = await backend.waitForCall()

        async let sLow = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10, priority: .low),
            stopSequences: [], tools: [], toolChoice: nil
        )
        async let sNormal = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10, priority: .normal),
            stopSequences: [], tools: [], toolChoice: nil
        )

        await waitForQueueDepth(runtime, depth: 2)

        await backend.release(id: first.id)
        _ = try await collectAll(s1)

        let second = await backend.waitForCall()
        #expect(second.priority == .normal, "normal-priority request should be dispatched before low")
        await backend.release(id: second.id)
        _ = try await collectAll(sNormal)

        let third = await backend.waitForCall()
        await backend.release(id: third.id)
        _ = try await collectAll(sLow)
    }

    @Test("mixed priority queue: high then normal then low dispatch order")
    func mixedPriorityDispatchOrder() async throws {
        let backend = PriorityTrackingBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 1, maxQueueDepth: 10)

        async let s1 = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10, priority: .normal),
            stopSequences: [], tools: [], toolChoice: nil
        )
        let first = await backend.waitForCall()

        async let sLow = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10, priority: .low),
            stopSequences: [], tools: [], toolChoice: nil
        )
        async let sNormal = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10, priority: .normal),
            stopSequences: [], tools: [], toolChoice: nil
        )
        async let sHigh = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10, priority: .high),
            stopSequences: [], tools: [], toolChoice: nil
        )

        await waitForQueueDepth(runtime, depth: 3)

        await backend.release(id: first.id)
        _ = try await collectAll(s1)

        let second = await backend.waitForCall()
        #expect(second.priority == .high)
        await backend.release(id: second.id)
        _ = try await collectAll(sHigh)

        let third = await backend.waitForCall()
        #expect(third.priority == .normal)
        await backend.release(id: third.id)
        _ = try await collectAll(sNormal)

        let fourth = await backend.waitForCall()
        #expect(fourth.priority == .low)
        await backend.release(id: fourth.id)
        _ = try await collectAll(sLow)
    }

    @Test("activeSlotCount returns number of running slots")
    func activeSlotCountReflectsRunningSlots() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 2)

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

    @Test("pendingQueueDepth returns count of queued requests")
    func pendingQueueDepthReflectsQueueSize() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 1, maxQueueDepth: 5)

        async let s1 = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )
        let id1 = await backend.waitForCall()

        async let s2 = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )
        async let s3 = runtime.streamWithTools(
            modelPath: "/m", modelName: "m",
            messages: emptyMessages(),
            generation: .init(temperature: nil, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )

        await waitForQueueDepth(runtime, depth: 2)

        let depth = await runtime.pendingQueueDepth()
        #expect(depth == 2)

        await backend.release(id: id1)
        _ = try await collectAll(s1)

        let id2 = await backend.waitForCall()
        await backend.release(id: id2)
        _ = try await collectAll(s2)

        let id3 = await backend.waitForCall()
        await backend.release(id: id3)
        _ = try await collectAll(s3)
    }

    @Test("queueStatusSnapshot returns an atomic scheduler snapshot")
    func queueStatusSnapshotReflectsRuntimeState() async throws {
        let backend = ControllableBackend()
        let runtime = makeRuntime(backend: backend, maxConcurrentSlots: 2, maxQueueDepth: 5)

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

        _ = await backend.waitForCall()
        _ = await backend.waitForCall()

        let queued = Task<Void, Error> {
            let stream = try await runtime.streamWithTools(
                modelPath: "/m", modelName: "m",
                messages: emptyMessages(),
                generation: .init(temperature: nil, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try await collectAll(stream)
        }

        await waitForQueueDepth(runtime, depth: 1)

        let snapshot = await runtime.queueStatusSnapshot()
        #expect(snapshot.activeSlots == 2)
        #expect(snapshot.queueDepth == 1)
        #expect(snapshot.slotCapacity == 2)
        #expect(snapshot.queueCapacity == 5)

        await backend.releaseAll()
        _ = try await s1
        _ = try await s2
        let id = await backend.waitForCall()
        await backend.release(id: id)
        try? await queued.value
    }
}
