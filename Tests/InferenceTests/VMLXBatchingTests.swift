import Foundation
@testable import Inference
import LLMServerModels
import Testing

private let mlxRuntimeTestsEnabled = ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"

private enum BatchingTestTimeoutError: Error {
    case timedOut(String)
}

private func collectBatchingStream(
    _ stream: AsyncThrowingStream<String, Error>
) async throws -> [String] {
    var result: [String] = []
    for try await token in stream {
        result.append(token)
    }
    return result
}

private func withBatchingTimeout<T: Sendable>(
    _ duration: Duration,
    _ label: String,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask {
            try await operation()
        }
        group.addTask {
            try await Task.sleep(for: duration)
            throw BatchingTestTimeoutError.timedOut(label)
        }

        let result = try await group.next()!
        group.cancelAll()
        return result
    }
}

struct VMLXBatchingTests {
    @Test("GenerationSessionManager direct pass-through when no slot management")
    func directPassThrough() async {
        let backend = RecordingBackend()
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 4,
            maxQueueDepth: 10
        )
        #expect(await runtime.activeSlotCount() == 0)
        #expect(await runtime.pendingQueueDepth() == 0)
    }

    @Test("GenerationSessionManager queues requests up to queue depth")
    func queueDepth() async throws {
        let backend = SlowBackend(delay: 0.5)
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 1,
            maxQueueDepth: 2
        )
        let modelPath = "/tmp/test-model"
        let modelName = "test-model"
        let msg = OpenAIModels.ChatMessage(role: "user", content: .text("hi"))
        let first = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: modelPath,
                modelName: modelName,
                messages: [msg],
                generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                stopSequences: [],
                tools: [],
                toolChoice: .auto
            )
            _ = try? await collectBatchingStream(stream)
        }
        let second = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: modelPath,
                modelName: modelName,
                messages: [msg],
                generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                stopSequences: [],
                tools: [],
                toolChoice: .auto
            )
            _ = try? await collectBatchingStream(stream)
        }
        let third = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: modelPath,
                modelName: modelName,
                messages: [msg],
                generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                stopSequences: [],
                tools: [],
                toolChoice: .auto
            )
            _ = try? await collectBatchingStream(stream)
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await runtime.pendingQueueDepth() == 2)
        #expect(await runtime.activeSlotCount() == 1)

        do {
            _ = try await runtime.streamWithTools(
                modelPath: modelPath,
                modelName: modelName,
                messages: [msg],
                generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                stopSequences: [],
                tools: [],
                toolChoice: .auto
            )
            Issue.record("Expected SchedulerError.queueFull")
        } catch SchedulerError.queueFull {
            _ = await first.result
            _ = await second.result
            _ = await third.result
        }
    }

    @Test("RuntimeConfig enables compiled batch decode for BatchEngine path")
    func runtimeConfigEnablesCompiledBatchDecode() {
        let config = RuntimeConfig(topP: 0.9, kvBits: nil, kvGroup: 64, quantStart: 0, maxKV: 8192, prefillStep: 1024)

        let parameters = config.makeParameters(
            temperature: 0.4,
            maxTokens: 123
        )

        #expect(parameters.enableCompiledBatchDecode)
        #expect(parameters.compiledBatchBuckets == [1, 2, 4])
    }

    @Test("batch-aware runtime dispatches queued requests when slots free")
    func batchAwareRuntimeDispatchesQueuedRequestsWhenSlotsFree() async throws {
        let backend = BatchAwareBlockingBackend()
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 1,
            maxQueueDepth: 10
        )

        let first = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/tmp/test-model",
                modelName: "test-model",
                messages: [.init(role: "user", content: .text("hi"))],
                generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                stopSequences: [],
                tools: [],
                toolChoice: .auto
            )
            return try await collectBatchingStream(stream)
        }
        let second = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/tmp/test-model",
                modelName: "test-model",
                messages: [.init(role: "user", content: .text("hi"))],
                generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                stopSequences: [],
                tools: [],
                toolChoice: .auto
            )
            return try await collectBatchingStream(stream)
        }

        do {
            let id1 = try await withBatchingTimeout(.seconds(2), "first backend dispatch") {
                await backend.waitForCall()
            }
            #expect(await runtime.pendingQueueDepth() == 1)

            await backend.release(id: id1)

            let id2 = try await withBatchingTimeout(.seconds(2), "second backend dispatch") {
                await backend.waitForCall()
            }
            #expect(id1 != id2)

            await backend.release(id: id2)
            _ = try await first.value
            _ = try await second.value
        } catch {
            first.cancel()
            second.cancel()
            await backend.releaseAll()
            _ = await first.result
            _ = await second.result
            throw error
        }
    }

    @Test("batch-aware runtime reports backend queue and active metrics")
    func batchAwareRuntimeReportsBackendMetrics() async {
        let backend = SnapshotBackend(snapshot: .init(pendingCount: 2, activeCount: 1))
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 4,
            maxQueueDepth: 10
        )

        #expect(await runtime.pendingQueueDepth() == 2)
        #expect(await runtime.activeSlotCount() == 1)

        let snapshot = await runtime.queueStatusSnapshot()
        #expect(snapshot.queueDepth == 2)
        #expect(snapshot.activeSlots == 1)
        #expect(snapshot.queueCapacity == 10)
        #expect(snapshot.slotCapacity == 4)
    }

    @Test("batch-aware runtime still sheds requests when ingress cap is exceeded")
    func batchAwareRuntimeStillEnforcesIngressCap() async throws {
        let backend = BatchAwareBlockingBackend()
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 1,
            maxQueueDepth: 1
        )

        let first = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/tmp/test-model",
                modelName: "test-model",
                messages: [.init(role: "user", content: .text("hi"))],
                generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                stopSequences: [],
                tools: [],
                toolChoice: .auto
            )
            _ = try? await collectBatchingStream(stream)
        }
        let second = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/tmp/test-model",
                modelName: "test-model",
                messages: [.init(role: "user", content: .text("hi"))],
                generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                stopSequences: [],
                tools: [],
                toolChoice: .auto
            )
            _ = try? await collectBatchingStream(stream)
        }

        do {
            let firstId = try await withBatchingTimeout(.seconds(2), "first ingress-capped dispatch") {
                await backend.waitForCall()
            }
            #expect(await runtime.pendingQueueDepth() == 1)

            do {
                _ = try await runtime.streamWithTools(
                    modelPath: "/tmp/test-model",
                    modelName: "test-model",
                    messages: [.init(role: "user", content: .text("hi"))],
                    generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                    stopSequences: [],
                    tools: [],
                    toolChoice: .auto
                )
                Issue.record("Expected SchedulerError.queueFull")
            } catch SchedulerError.queueFull {
                await backend.release(id: firstId)
                _ = try await withBatchingTimeout(.seconds(2), "queued ingress-capped dispatch") {
                    await backend.waitForCall()
                }
                await backend.releaseAll()
                _ = await first.result
                _ = await second.result
                return
            }

            await backend.releaseAll()
            _ = await first.result
            _ = await second.result
            Issue.record("Expected SchedulerError.queueFull")
        } catch {
            first.cancel()
            second.cancel()
            await backend.releaseAll()
            _ = await first.result
            _ = await second.result
            throw error
        }
    }

    @Test("abandoning stream releases backend work promptly", .timeLimit(.minutes(1)))
    func abandoningStreamReleasesBackendWorkPromptly() async throws {
        let backend = TerminationAwareBackend()
        let runtime = GenerationSessionManager(
            generationBackend: backend,
            maxConcurrentSlots: 1,
            maxQueueDepth: 10
        )

        let consumer = Task {
            let stream = try await runtime.streamWithTools(
                modelPath: "/tmp/test-model",
                modelName: "test-model",
                messages: [.init(role: "user", content: .text("hi"))],
                generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                stopSequences: [],
                tools: [],
                toolChoice: .auto
            )

            for try await chunk in stream {
                #expect(chunk == "first")
            }
        }

        try await withBatchingTimeout(.seconds(2), "first token arrival") {
            await backend.waitForFirstToken()
        }
        consumer.cancel()
        try await withBatchingTimeout(.seconds(2), "stream termination callback") {
            await backend.waitForTermination()
        }
        _ = await consumer.result
    }
}

private actor RecordingBackend: GenerationBackend {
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
        continuation.finish()
        return stream
    }
}

private actor SlowBackend: GenerationBackend {
    let delay: TimeInterval

    init(delay: TimeInterval) {
        self.delay = delay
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
        let d = delay
        Task {
            try? await Task.sleep(for: .seconds(d))
            continuation.finish()
        }
        return stream
    }
}

private actor SnapshotBackend: GenerationBackend {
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
        let (stream, continuation) = AsyncThrowingStream<ModelRuntimeEvent, Error>.makeStream()
        continuation.finish()
        return stream
    }

    func concurrencySnapshot() async -> BackendConcurrencySnapshot? {
        snapshot
    }
}

private actor BatchAwareBlockingBackend: GenerationBackend {
    struct Call {
        let id: String
        let continuation: CheckedContinuation<Void, Never>
    }

    private var activeCalls: [String: Call] = [:]
    private var arrivals: [String] = []
    private var waiters: [CheckedContinuation<String, Never>] = []

    func waitForCall() async -> String {
        if !arrivals.isEmpty {
            return arrivals.removeFirst()
        }
        return await withCheckedContinuation { waiters.append($0) }
    }

    func releaseAll() {
        for call in activeCalls.values {
            call.continuation.resume()
        }
        activeCalls.removeAll()
    }

    func release(id: String) {
        activeCalls[id]?.continuation.resume()
        activeCalls.removeValue(forKey: id)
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

    func concurrencySnapshot() async -> BackendConcurrencySnapshot? {
        .init(pendingCount: 0, activeCount: 0)
    }
}

private actor TerminationAwareBackend: GenerationBackend {
    private var terminated = false
    private var terminationWaiters: [CheckedContinuation<Void, Never>] = []
    private var firstTokenWaiters: [CheckedContinuation<Void, Never>] = []

    func waitForTermination() async {
        if terminated {
            return
        }
        await withCheckedContinuation { terminationWaiters.append($0) }
    }

    func waitForFirstToken() async {
        await withCheckedContinuation { firstTokenWaiters.append($0) }
    }

    private func markTerminated() {
        guard !terminated else { return }
        terminated = true
        for waiter in terminationWaiters {
            waiter.resume()
        }
        terminationWaiters.removeAll()
    }

    private func markFirstToken() {
        for waiter in firstTokenWaiters {
            waiter.resume()
        }
        firstTokenWaiters.removeAll()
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
        continuation.onTermination = { @Sendable _ in
            Task { await self.markTerminated() }
        }
        Task {
            await self.markFirstToken()
            continuation.yield(.tokens("first"))
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
            }
            continuation.finish()
        }
        return stream
    }

    func concurrencySnapshot() async -> BackendConcurrencySnapshot? {
        .init(pendingCount: 0, activeCount: 0)
    }
}
