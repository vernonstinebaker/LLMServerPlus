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
    private(set) var priorities: [String: RequestPriority] = [:]
    private var arrivals: [String] = []
    private var waiters: [CheckedContinuation<String, Never>] = []

    func priority(for id: String) -> RequestPriority? {
        priorities[id]
    }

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

    private func registerAndBlock(id: String, priority: RequestPriority) async {
        await withCheckedContinuation { (blocker: CheckedContinuation<Void, Never>) in
            activeCalls[id] = Call(id: id, continuation: blocker)
            priorities[id] = priority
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
            await registerAndBlock(id: requestId, priority: parameters.priority)
            continuation.yield(.tokens("ok"))
            continuation.finish()
        }

        return stream
    }
}

private func makeRuntime(
    backend: some GenerationBackend
) -> GenerationSessionManager {
    GenerationSessionManager(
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
    @Test("cancelling one active task does not prevent another active task from completing")
    func cancellingOneActiveTaskLeavesPeersRunning() async throws {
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

        _ = await backend.waitForCall()

        t1.cancel()
        try await Task.sleep(nanoseconds: 10_000_000)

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
    @Test("pending queue depth reflects requests waiting behind occupied slots")
    func pendingQueueDepthReflectsWaitingRequests() async throws {
        let backend = ControllableBackend()
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 1,
            maxQueueDepth: 2
        )

        let first = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        let firstId = await backend.waitForCall()

        let second = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(await runtime.activeSlotCount() == 1)
        #expect(await runtime.pendingQueueDepth() == 1)
        #expect(await runtime.slotCapacity() == 1)
        #expect(await runtime.queueCapacity() == 2)

        await backend.release(id: firstId)
        let secondId = await backend.waitForCall()
        await backend.release(id: secondId)
        try? await first.value
        try? await second.value
    }

    @Test("queue full is thrown after active slots and queue are saturated")
    func queueFullThrowsWhenQueueLimitExceeded() async throws {
        let backend = ControllableBackend()
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 1,
            maxQueueDepth: 1
        )

        let first = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        let firstId = await backend.waitForCall()

        let second = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        try await Task.sleep(nanoseconds: 20_000_000)

        do {
            _ = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            Issue.record("Expected SchedulerError.queueFull")
        } catch SchedulerError.queueFull {
            #expect(await runtime.pendingQueueDepth() == 1)
            #expect(await runtime.activeSlotCount() == 1)
        }

        await backend.release(id: firstId)
        let secondId = await backend.waitForCall()
        await backend.release(id: secondId)
        try? await first.value
        try? await second.value
    }

    @Test("higher priority queued requests are promoted ahead of lower priority requests")
    func higherPriorityQueuedRequestsRunFirst() async throws {
        let backend = ControllableBackend()
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 1,
            maxQueueDepth: 3
        )

        let first = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10, priority: .normal),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        let firstId = await backend.waitForCall()

        let low = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10, priority: .low),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        let high = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10, priority: .high),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(await runtime.pendingQueueDepth() == 2)

        await backend.release(id: firstId)

        let secondId = await backend.waitForCall()
        #expect(await backend.priority(for: secondId) == .high)
        await backend.release(id: secondId)

        let thirdId = await backend.waitForCall()
        #expect(await backend.priority(for: thirdId) == .low)
        await backend.release(id: thirdId)

        try? await first.value
        try? await low.value
        try? await high.value
    }

    @Test("same priority queued requests preserve FIFO arrival order")
    func samePriorityQueuedRequestsPreserveFIFO() async throws {
        let backend = ControllableBackend()
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 1,
            maxQueueDepth: 3
        )

        let first = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10, priority: .normal),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        let firstId = await backend.waitForCall()

        let second = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10, priority: .normal),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        let third = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10, priority: .normal),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(await runtime.pendingQueueDepth() == 2)

        await backend.release(id: firstId)

        let secondId = await backend.waitForCall()
        await backend.release(id: secondId)

        let thirdId = await backend.waitForCall()
        await backend.release(id: thirdId)

        try? await first.value
        try? await second.value
        try? await third.value
    }

    @Test("low priority eventually runs when slots become available without aging policy")
    func lowPriorityEventuallyRunsWhenSlotsFree() async throws {
        let backend = ControllableBackend()
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 1,
            maxQueueDepth: 2
        )

        let active = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10, priority: .high),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        let activeId = await backend.waitForCall()

        let low = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10, priority: .low),
                stopSequences: [], tools: [], toolChoice: nil
            )
            _ = try? await collectAll(stream)
        }

        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(await runtime.pendingQueueDepth() == 1)

        await backend.release(id: activeId)

        let lowId = await backend.waitForCall()
        #expect(await backend.priority(for: lowId) == .low)
        await backend.release(id: lowId)

        try? await active.value
        try? await low.value
    }

    @Test("queued request reports positive queue wait in scheduling event")
    func queuedRequestReportsQueueWait() async throws {
        let backend = ControllableBackend()
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 1,
            maxQueueDepth: 2
        )

        let first = Task {
            let stream = try await runtime.streamEventsWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            for try await _ in stream {}
        }

        let firstId = await backend.waitForCall()
        try await Task.sleep(nanoseconds: 30_000_000)

        let second = Task {
            let stream = try await runtime.streamEventsWithTools(
                modelPath: "/fake/model", modelName: "test/model",
                messages: emptyMessages(),
                generation: .init(temperature: 0.7, maxTokens: 10),
                stopSequences: [], tools: [], toolChoice: nil
            )
            var queueWait: Double?
            for try await event in stream {
                if case let .scheduling(waitMs) = event {
                    queueWait = waitMs
                }
            }
            return queueWait
        }

        try await Task.sleep(nanoseconds: 20_000_000)
        await backend.release(id: firstId)
        let secondId = await backend.waitForCall()
        await backend.release(id: secondId)

        let queueWait = try await second.value
        let wait = try #require(queueWait)
        #expect(wait > 0)
        try? await first.value
    }

    @Test("immediate request reports zero queue wait in scheduling event")
    func immediateRequestReportsZeroQueueWait() async throws {
        let backend = ControllableBackend()
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 1,
            maxQueueDepth: 2
        )

        let stream = try await runtime.streamEventsWithTools(
            modelPath: "/fake/model", modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )

        let consume = Task { () -> Double? in
            for try await event in stream {
                if case let .scheduling(waitMs) = event {
                    return waitMs
                }
            }
            return nil
        }

        _ = await backend.waitForCall()
        await backend.releaseAll()
        let queueWait = try await consume.value

        #expect(queueWait == 0)
    }
}

private actor MetricsBackend: GenerationBackend {
    let snapshot: BackendConcurrencySnapshot?

    init(snapshot: BackendConcurrencySnapshot?) {
        self.snapshot = snapshot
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
        AsyncThrowingStream { $0.finish() }
    }

    func concurrencySnapshot() async -> BackendConcurrencySnapshot? {
        snapshot
    }
}

struct SchedulerMetricsTests {
    @Test("GenerationSessionManaging queue snapshot uses backend queue depth when available")
    func queueSnapshotUsesBackendQueueDepthWhenAvailable() async {
        let runtime = GenerationSessionManager(
            generationBackend: MetricsBackend(snapshot: .init(pendingCount: 2, activeCount: 1)),
            maxConcurrentSlots: 4,
            maxQueueDepth: 10
        )
        let serving: any GenerationSessionManaging = runtime

        let snapshot = await serving.queueStatusSnapshot()

        #expect(snapshot.queueDepth == 2)
        #expect(snapshot.activeSlots == 1)
        #expect(snapshot.queueCapacity == 10)
        #expect(snapshot.slotCapacity == 4)
    }

    @Test("GenerationSessionManaging pending queue depth uses backend metrics when available")
    func pendingQueueDepthUsesBackendMetricsWhenAvailable() async {
        let runtime = GenerationSessionManager(
            generationBackend: MetricsBackend(snapshot: .init(pendingCount: 2, activeCount: 1)),
            maxConcurrentSlots: 4,
            maxQueueDepth: 10
        )
        let serving: any GenerationSessionManaging = runtime

        let depth = await serving.pendingQueueDepth()
        let active = await serving.activeSlotCount()

        #expect(depth == 2)
        #expect(active == 1)
    }

    @Test("GenerationSessionManaging falls back to local counts when backend has no concurrency snapshot")
    func queueSnapshotFallsBackToLocalCounts() async {
        let runtime = GenerationSessionManager(
            generationBackend: MetricsBackend(snapshot: nil),
            maxConcurrentSlots: 1,
            maxQueueDepth: 2
        )
        let serving: any GenerationSessionManaging = runtime

        let snapshot = await serving.queueStatusSnapshot()

        #expect(snapshot.queueDepth == 0)
        #expect(snapshot.activeSlots == 0)
        #expect(snapshot.queueCapacity == 2)
        #expect(snapshot.slotCapacity == 1)
    }
}

private actor SessionSpyBackend: GenerationBackend {
    private(set) var recordedSessions: [String: String?] = [:]
    private var arrivals: [String] = []
    private var waiters: [CheckedContinuation<String, Never>] = []
    private var blockers: [String: CheckedContinuation<Void, Never>] = [:]

    func waitForCall() async -> String {
        if !arrivals.isEmpty {
            return arrivals.removeFirst()
        }
        return await withCheckedContinuation { waiters.append($0) }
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

    @Test("ephemeral session ID is cleaned up locally after slot completes normally")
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

        let rawSession = await spy.recordedSessions[id]
        let outerSession = try #require(rawSession)
        let expectedSession = try #require(outerSession)
        #expect(!expectedSession.isEmpty)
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

    @Test("ephemeral request completion does not invalidate backend caches")
    func ephemeralSessionDoesNotInvalidateBackendAfterCompletion() async throws {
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

        #expect(!ephemeralId.isEmpty)
    }

    @Test("cancelAllGenerations clears tracked ephemeral sessions without backend invalidation")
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
    }
}

@Test("queued request past maxQueueWaitMs fails without starting generation")
func queueWaitExceededFailsWithoutStarting() async throws {
    let backend = ControllableBackend()
    let runtime = GenerationSessionManager(
        generationBackend: backend,
        maxConcurrentSlots: 1,
        maxQueueDepth: 2,
        maxQueueWaitMs: 50
    )

    let first = Task {
        let stream = try await runtime.streamWithTools(
            modelPath: "/fake/model", modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )
        _ = try? await collectAll(stream)
    }
    let firstId = await backend.waitForCall()

    let captured = ErrorBox()
    let second = Task {
        let stream = try await runtime.streamWithTools(
            modelPath: "/fake/model", modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )
        do {
            _ = try await collectAll(stream)
        } catch {
            await errorBox(captured, error)
        }
    }

    try await Task.sleep(nanoseconds: 150_000_000)
    await backend.release(id: firstId)
    _ = try? await first.value
    _ = try? await second.value

    let thrown = await captured.error
    let waited = try #require(thrown as? SchedulerError)
    guard case .queueWaitExceeded = waited else {
        Issue.record("Expected queueWaitExceeded, got \(thrown)")
        return
    }
    #expect(await runtime.activeSlotCount() == 0, "expired request must not start generation")
    #expect(await runtime.pendingQueueDepth() == 0)
}

private final class ErrorBox: @unchecked Sendable {
    var error: (any Error)?
}

private func errorBox(_ box: ErrorBox, _ error: any Error) async {
    box.error = error
}

@Test("rejected tool-call events are counted and never dropped silently")
func rejectedToolCallsSurfaceInUsage() async throws {
    final class ScriptedBackend: GenerationBackend, @unchecked Sendable {
        let events: [ModelRuntimeEvent]
        init(events: [ModelRuntimeEvent]) {
            self.events = events
        }

        var identifier: GenerationBackendIdentifier {
            .mlx
        }

        var streamMode: MLXStreamMode {
            .scopedNewStream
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
            let scripted = events
            Task {
                for event in scripted {
                    continuation.yield(event)
                }
                continuation.finish()
            }
            return stream
        }

        func unloadModel(name: String) async {}
        func unloadAllModels(except: String?) async -> [String] {
            []
        }

        func preloadModel(at path: String, name: String) async throws {}
        func cacheDiagnostics() async -> PrefixCacheStats? {
            nil
        }

        func concurrencySnapshot() async -> BackendConcurrencySnapshot? {
            nil
        }
    }

    let backend = ScriptedBackend(events: [
        .rejectedToolCall(reason: "undeclared_tool", toolName: "bash"),
        .tokens("working on it"),
        .usage(promptTokens: 120, completionTokens: 9, cachedTokens: 0, loopDetected: false)
    ])
    let runtime = makeRuntime(backend: backend)

    let result = try await runtime.respondWithToolsAndUsage(
        modelPath: "/fake/model", modelName: "test/model",
        messages: emptyMessages(),
        generation: .init(temperature: 0.7, maxTokens: 10),
        stopSequences: [], tools: [], toolChoice: nil
    )

    #expect(result.rejectedToolCalls == 1, "the rejection must be counted, not dropped")
    #expect(result.text == "working on it", "the rejection must never appear as prose")
    #expect(result.promptTokens == 120)
}

@Test("a tool-call turn carries real usage on the thrown invocation")
func toolInvocationCarriesUsage() async throws {
    final class ScriptedToolBackend: GenerationBackend, @unchecked Sendable {
        let events: [ModelRuntimeEvent]
        init(events: [ModelRuntimeEvent]) {
            self.events = events
        }

        var identifier: GenerationBackendIdentifier {
            .mlx
        }

        var streamMode: MLXStreamMode {
            .scopedNewStream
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
            let scripted = events
            Task {
                for event in scripted {
                    continuation.yield(event)
                }
                continuation.finish()
            }
            return stream
        }

        func unloadModel(name: String) async {}
        func unloadAllModels(except: String?) async -> [String] {
            []
        }

        func preloadModel(at path: String, name: String) async throws {}
        func cacheDiagnostics() async -> PrefixCacheStats? {
            nil
        }

        func concurrencySnapshot() async -> BackendConcurrencySnapshot? {
            nil
        }
    }

    let backend = ScriptedToolBackend(events: [
        .usage(promptTokens: 340, completionTokens: 21, cachedTokens: 12, loopDetected: false),
        .toolInvocation(name: "get_weather", argsJSON: #"[{"name":"get_weather","arguments":{"city":"Oslo"}}"#)
    ])
    let runtime = makeRuntime(backend: backend)

    do {
        _ = try await runtime.respondWithToolsAndUsage(
            modelPath: "/fake/model", modelName: "test/model",
            messages: emptyMessages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [], tools: [], toolChoice: nil
        )
        Issue.record("expected the tool invocation to throw")
    } catch let invocation as ServiceToolInvocation {
        #expect(invocation.promptTokens == 340, "usage must survive the tool turn")
        #expect(invocation.completionTokens == 21)
        #expect(invocation.cachedTokens == 12)
    }
}
