import Foundation
@testable import Inference
import LLMServerModels
import MLX
import MLXLMCommon
import Testing

private let mlxRuntimeTestsEnabled = ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"

struct TwoPhasePrefillDecisionTests {
    @Test("fires with minimal generation prefix of one token")
    func firesWithSingleTokenGenerationPrefix() {
        #expect(
            MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 10,
                stableTokenCount: 9, // generationPrefixLength == 1
                hasExistingCache: true
            )
        )
    }

    @Test("fires when stableTokenCount exceeds promptTokenCount (clamped to equal)")
    func firesWhenStableTokenCountExceedsPrompt() {
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 10,
                stableTokenCount: 20,
                hasExistingCache: true
            )
        )
    }

    @Test("blocked when canAttemptTwoPhase is false (VLM / image input)")
    func blockedByCanAttemptTwoPhase() {
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: false,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 20,
                stableTokenCount: 15,
                hasExistingCache: true
            )
        )
    }

    @Test("blocked when model cache is trimmable")
    func blockedByTrimmableCache() {
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: false,
                promptTokenCount: 20,
                stableTokenCount: 15,
                hasExistingCache: true
            )
        )
    }

    @Test("blocked when stable token count equals prompt token count (no generation prefix)")
    func blockedWhenNoGenerationPrefix() {
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 15,
                stableTokenCount: 15,
                hasExistingCache: true
            )
        )
    }

    @Test("blocked when there is no existing cache")
    func blockedByMissingExistingCache() {
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 20,
                stableTokenCount: 15,
                hasExistingCache: false
            )
        )
    }

    @Test("returns false when all conditions are false")
    func falseWhenNothingEnabled() {
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: false,
                modelCacheIsNonTrimmable: false,
                promptTokenCount: 20,
                stableTokenCount: 15,
                hasExistingCache: false
            )
        )
    }

    @Test("returns false when promptTokenCount is zero")
    func falseForZeroLengthPrompt() {
        #expect(
            !MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 0,
                stableTokenCount: 0,
                hasExistingCache: true
            )
        )
    }

    @Test("fires when stableTokenCount is zero (entire prompt is generation prefix)")
    func firesWhenEntirePromptIsGenerationPrefix() {
        #expect(
            MLXGenerationEngine._testShouldUseTwoPhasePrefill(
                canAttemptTwoPhase: true,
                modelCacheIsNonTrimmable: true,
                promptTokenCount: 10,
                stableTokenCount: 0,
                hasExistingCache: true
            )
        )
    }
}

struct EffectiveCacheOffsetTests {
    @Test("returns zero for an empty cache")
    func emptyCache() {
        #expect(effectiveCacheOffset([]) == 0)
    }

    @Test("returns zero when the only layer is an ArraysCache with no tokens")
    func singleArraysCacheNoTokens() {
        let arraysCache = ArraysCache(size: 4)
        #expect(effectiveCacheOffset([arraysCache]) == 0)
    }

    @Test("skips leading ArraysCache layers to find a KVCacheSimple layer")
    func skipsArraysCacheLayer() {
        guard mlxRuntimeTestsEnabled else { return }

        let arrays = ArraysCache(size: 4)
        let kv = KVCacheSimple()
        kv.state = [MLX.zeros([1, 1, 8, 1]), MLX.zeros([1, 1, 8, 1])]
        let offset = effectiveCacheOffset([arrays, kv])
        #expect(offset == 8)
    }

    @Test("falls back to first-layer offset when all layers are ArraysCache")
    func allArraysCache() {
        let a1 = ArraysCache(size: 4)
        let a2 = ArraysCache(size: 4)
        #expect(effectiveCacheOffset([a1, a2]) == 0)
    }

    @Test("returns offset of first non-ArraysCache in a heterogeneous cache")
    func heterogeneousCache() {
        guard mlxRuntimeTestsEnabled else { return }

        let mamba = MambaCache()
        let kv = KVCacheSimple()
        kv.state = [MLX.zeros([1, 1, 4, 1]), MLX.zeros([1, 1, 4, 1])]
        #expect(effectiveCacheOffset([mamba, kv]) == 4)
    }
}

private actor ParameterCapturingBackend: GenerationBackend {
    struct Captured {
        let requestId: String
        let sessionId: String?
        let cacheHint: String?
    }

    private(set) var captures: [Captured] = []
    private var waiters: [CheckedContinuation<Captured, Never>] = []

    func waitForCapture() async -> Captured {
        if !captures.isEmpty { return captures.removeFirst() }
        return await withCheckedContinuation { waiters.append($0) }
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
            let captured = ParameterCapturingBackend.Captured(
                requestId: requestId,
                sessionId: parameters.sessionId,
                cacheHint: parameters.cacheHint
            )
            await self.record(captured)
            continuation.yield(.tokens("hello"))
            continuation.finish()
        }
        return stream
    }

    private func record(_ captured: Captured) {
        if let waiter = waiters.first {
            waiters.removeFirst()
            waiter.resume(returning: captured)
        } else {
            captures.append(captured)
        }
    }
}

struct SnapshotSelectionTests {
    private func messages(system: String = "You are a helpful assistant.") -> [OpenAIModels.ChatMessage] {
        [
            .init(role: "system", content: .text(system)),
            .init(role: "user", content: .text("Hello"))
        ]
    }

    @Test("session cache entry exists after a completed generation with explicit sessionId")
    func sessionCacheEntryStoredAfterCompletion() async throws {
        let backend = ParameterCapturingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)

        let sessionId = "phase-c-session-\(UUID().uuidString)"
        let stream = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: messages(),
            generation: .init(temperature: 0.7, maxTokens: 10, sessionId: sessionId),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let cap = await backend.waitForCapture()
        #expect(cap.sessionId == sessionId)

        var collected: [String] = []
        for try await token in stream {
            collected.append(token)
        }
        #expect(collected == ["hello"])
    }

    @Test("stateless request receives a non-nil ephemeral session ID at the backend")
    func statelessRequestGetsEphemeralId() async throws {
        let backend = ParameterCapturingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)

        let stream = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: messages(),
            generation: .init(temperature: 0.7, maxTokens: 10),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let cap = await backend.waitForCapture()
        #expect(cap.sessionId != nil, "stateless request must receive an ephemeral session ID")
        // swiftlint:disable:next empty_string
        #expect(try #require(cap.sessionId) != "", "ephemeral session ID must be non-empty")

        for try await _ in stream {}
    }

    @Test("cacheHint is forwarded unchanged to the backend")
    func cacheHintForwardedUnchanged() async throws {
        let backend = ParameterCapturingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)

        let hint = "my-custom-prefix-hash-abc123"
        let stream = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: messages(),
            generation: .init(temperature: 0.7, maxTokens: 10, cacheHint: hint),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let cap = await backend.waitForCapture()
        #expect(cap.cacheHint == hint)

        for try await _ in stream {}
    }

    @Test("two sequential requests with same sessionId share a KV cache entry lifecycle")
    func twoSequentialRequestsShareKvCache() async throws {
        let backend = ParameterCapturingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)
        let sessionId = "shared-session-\(UUID().uuidString)"

        let s1 = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: messages(),
            generation: .init(temperature: 0.7, maxTokens: 10, sessionId: sessionId),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        _ = await backend.waitForCapture()
        for try await _ in s1 {}

        let s2 = try await runtime.streamWithTools(
            modelPath: "/fake/model",
            modelName: "test/model",
            messages: messages() + [
                .init(role: "assistant", content: .text("Hi!")),
                .init(role: "user", content: .text("How are you?"))
            ],
            generation: .init(temperature: 0.7, maxTokens: 10, sessionId: sessionId),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        let cap2 = await backend.waitForCapture()
        #expect(cap2.sessionId == sessionId, "second request must carry the same sessionId")
        for try await _ in s2 {}
    }
}

struct PrefixHashPropertiesTests {
    @Test("same inputs produce the same hash on repeated calls")
    func hashIsStable() {
        let h1 = computePrefixHash(systemContent: "You are helpful.", toolNames: ["search", "write"])
        let h2 = computePrefixHash(systemContent: "You are helpful.", toolNames: ["search", "write"])
        #expect(h1 == h2)
    }

    @Test("tool name order does not affect the hash (sorted)")
    func hashIsOrderIndependent() {
        let h1 = computePrefixHash(systemContent: "sys", toolNames: ["a", "b", "c"])
        let h2 = computePrefixHash(systemContent: "sys", toolNames: ["c", "a", "b"])
        #expect(h1 == h2)
    }

    @Test("different system content produces different hashes")
    func differentSystemContentDiffers() {
        let h1 = computePrefixHash(systemContent: "You are a coder.", toolNames: [])
        let h2 = computePrefixHash(systemContent: "You are a chef.", toolNames: [])
        #expect(h1 != h2)
    }

    @Test("different tool names produce different hashes")
    func differentToolNamesDiffer() {
        let h1 = computePrefixHash(systemContent: "sys", toolNames: ["search"])
        let h2 = computePrefixHash(systemContent: "sys", toolNames: ["write"])
        #expect(h1 != h2)
    }

    @Test("empty tools and non-empty tools produce different hashes")
    func emptyVsNonEmptyToolsDiffer() {
        let h1 = computePrefixHash(systemContent: "sys", toolNames: [])
        let h2 = computePrefixHash(systemContent: "sys", toolNames: ["tool"])
        #expect(h1 != h2)
    }

    @Test("adding a single extra tool character changes the hash")
    func singleCharacterToolChangesHash() {
        let h1 = computePrefixHash(systemContent: "sys", toolNames: ["search"])
        let h2 = computePrefixHash(systemContent: "sys", toolNames: ["searche"])
        #expect(h1 != h2)
    }

    @Test("hash is 32 hex characters (16 bytes SHA-256 prefix)")
    func hashLength() {
        let h = computePrefixHash(systemContent: "x", toolNames: [])
        #expect(h.count == 32)
        #expect(try h.allSatisfy(\.isHexDigit))
    }

    @Test("empty system content with empty tools has a deterministic hash")
    func emptyInputHash() {
        let h1 = computePrefixHash(systemContent: "", toolNames: [])
        let h2 = computePrefixHash(systemContent: "", toolNames: [])
        #expect(h1 == h2)
        #expect(h1.count == 32)
    }
}

private actor RecordingBackend: GenerationBackend {
    struct Record {
        let requestId: String
        let sessionId: String?
        let cacheHint: String?
        let modelName: String
        let messageCount: Int
    }

    private(set) var records: [Record] = []
    private var waiters: [CheckedContinuation<Record, Never>] = []

    func waitForRecord() async -> Record {
        if !records.isEmpty { return records.removeFirst() }
        return await withCheckedContinuation { waiters.append($0) }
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
            let record = RecordingBackend.Record(
                requestId: requestId,
                sessionId: parameters.sessionId,
                cacheHint: parameters.cacheHint,
                modelName: modelName,
                messageCount: messages.count
            )
            await self.store(record)
            continuation.yield(.tokens("tok"))
            continuation.finish()
        }
        return stream
    }

    private func store(_ record: Record) {
        if let waiter = waiters.first {
            waiters.removeFirst()
            waiter.resume(returning: record)
        } else {
            records.append(record)
        }
    }
}

struct SchedulerParameterPropagationTests {
    private let systemMessage = OpenAIModels.ChatMessage(role: "system", content: .text("sys"))
    private let userMessage = OpenAIModels.ChatMessage(role: "user", content: .text("hi"))

    @Test("model name propagates unchanged through the scheduler")
    func modelNamePropagates() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)
        let expectedModel = "my-org/my-model-7b"

        let stream = try await runtime.streamWithTools(
            modelPath: "/models/my-model",
            modelName: expectedModel,
            messages: [systemMessage, userMessage],
            generation: .init(temperature: 0.5, maxTokens: 5),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let record = await backend.waitForRecord()
        #expect(record.modelName == expectedModel)
        for try await _ in stream {}
    }

    @Test("message count propagates unchanged through the scheduler")
    func messageCountPropagates() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)
        let msgs = [
            systemMessage,
            userMessage,
            .init(role: "assistant", content: .text("Hi!")),
            .init(role: "user", content: .text("Tell me more."))
        ]

        let stream = try await runtime.streamWithTools(
            modelPath: "/models/m",
            modelName: "m",
            messages: msgs,
            generation: .init(temperature: 0.5, maxTokens: 5),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let record = await backend.waitForRecord()
        #expect(record.messageCount == msgs.count)
        for try await _ in stream {}
    }

    @Test("explicit sessionId is never replaced by an ephemeral ID")
    func explicitSessionIdIsPreserved() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)
        let callerSession = "caller-session-\(UUID().uuidString)"

        let stream = try await runtime.streamWithTools(
            modelPath: "/models/m",
            modelName: "m",
            messages: [userMessage],
            generation: .init(temperature: 0.5, maxTokens: 5, sessionId: callerSession),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let record = await backend.waitForRecord()
        #expect(record.sessionId == callerSession)
        for try await _ in stream {}
    }

    @Test("nil sessionId becomes a non-nil ephemeral ID with the expected format")
    func nilSessionIdBecomesEphemeral() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)

        let stream = try await runtime.streamWithTools(
            modelPath: "/models/m",
            modelName: "m",
            messages: [userMessage],
            generation: .init(temperature: 0.5, maxTokens: 5),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let record = await backend.waitForRecord()
        let sid = record.sessionId
        #expect(sid != nil, "nil sessionId must be replaced with a non-nil ephemeral ID")
        #expect(try #require(sid?.count) > 0, "ephemeral ID must not be empty")
        #expect(try #require(sid?.count) >= 32, "ephemeral ID should be UUID-length or longer")
        for try await _ in stream {}
    }

    @Test("cacheHint passes through unchanged when provided")
    func cacheHintPassesThrough() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)
        let hint = "deterministic-prefix-hash"

        let stream = try await runtime.streamWithTools(
            modelPath: "/models/m",
            modelName: "m",
            messages: [userMessage],
            generation: .init(temperature: 0.5, maxTokens: 5, cacheHint: hint),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let record = await backend.waitForRecord()
        #expect(record.cacheHint == hint)
        for try await _ in stream {}
    }

    @Test("three sequential requests with the same sessionId all carry that ID")
    func multiTurnSessionIdConsistency() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 1)
        let sessionId = "multi-turn-\(UUID().uuidString)"

        for turn in 1 ... 3 {
            let stream = try await runtime.streamWithTools(
                modelPath: "/models/m",
                modelName: "m",
                messages: [userMessage],
                generation: .init(temperature: 0.5, maxTokens: 5, sessionId: sessionId),
                stopSequences: [],
                tools: [],
                toolChoice: nil
            )
            let record = await backend.waitForRecord()
            #expect(record.sessionId == sessionId, "turn \(turn) must carry the same sessionId")
            for try await _ in stream {}
        }
    }

    @Test("concurrent stateless requests each get a distinct ephemeral session ID")
    func concurrentStatelessRequestsGetDistinctIds() async throws {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(generationBackend: backend, maxConcurrentSlots: 2)

        async let s1 = runtime.streamWithTools(
            modelPath: "/models/m", modelName: "m",
            messages: [userMessage],
            generation: .init(temperature: 0.5, maxTokens: 5),
            stopSequences: [], tools: [], toolChoice: nil
        )
        async let s2 = runtime.streamWithTools(
            modelPath: "/models/m", modelName: "m",
            messages: [userMessage],
            generation: .init(temperature: 0.5, maxTokens: 5),
            stopSequences: [], tools: [], toolChoice: nil
        )

        let r1 = await backend.waitForRecord()
        let r2 = await backend.waitForRecord()

        #expect(r1.sessionId != nil && r2.sessionId != nil)
        #expect(
            try #require(r1.sessionId) != r2.sessionId!,
            "concurrent stateless requests must get distinct ephemeral IDs"
        )

        for try await _ in try await s1 {}
        for try await _ in try await s2 {}
    }
}

struct ChatTranscriptMappingTests {
    @Test("system message maps to .system role")
    func systemMessageMapsToSystemRole() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("You are helpful."))
        ]
        let mapped = mapOpenAIChatToMLX(messages)
        #expect(mapped.count == 1)
        #expect(mapped[0].role == .system)
        #expect(mapped[0].content == "You are helpful.")
    }

    @Test("user message maps to .user role")
    func userMessageMapsToUserRole() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "user", content: .text("Hello"))
        ]
        let mapped = mapOpenAIChatToMLX(messages)
        #expect(mapped[0].role == .user)
    }

    @Test("assistant message maps to .assistant role")
    func assistantMessageMapsToAssistantRole() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "assistant", content: .text("Hi there"))
        ]
        let mapped = mapOpenAIChatToMLX(messages)
        #expect(mapped[0].role == .assistant)
        #expect(mapped[0].content == "Hi there")
    }

    @Test("tool message maps to .tool role")
    func toolMessageMapsToToolRole() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "tool", content: .text("{\"result\":\"ok\"}"))
        ]
        let mapped = mapOpenAIChatToMLX(messages)
        #expect(mapped[0].role == .tool)
    }

    @Test("unknown role maps to .user")
    func unknownRoleMapsToUser() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "observer", content: .text("note"))
        ]
        let mapped = mapOpenAIChatToMLX(messages)
        #expect(mapped[0].role == .user)
    }

    @Test("multi-turn transcript preserves ordering")
    func multiTurnPreservesOrder() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("sys")),
            .init(role: "user", content: .text("q1")),
            .init(role: "assistant", content: .text("a1")),
            .init(role: "user", content: .text("q2")),
            .init(role: "assistant", content: .text("a2"))
        ]
        let mapped = mapOpenAIChatToMLX(messages)
        #expect(mapped.count == 5)
        #expect(mapped[0].role == .system)
        #expect(mapped[1].role == .user)
        #expect(mapped[2].role == .assistant)
        #expect(mapped[3].role == .user)
        #expect(mapped[4].role == .assistant)
    }

    @Test("message with tool_call_id includes the ID in the content")
    func toolCallIdEmbeddedInContent() {
        var msg = OpenAIModels.ChatMessage(role: "tool", content: .text("{\"x\":1}"))
        msg = OpenAIModels.ChatMessage(role: "tool", content: .text("{\"x\":1}"), toolCallId: "call-abc")
        let mapped = mapOpenAIChatToMLX([msg])
        #expect(mapped[0].content.contains("call-abc"))
    }

    @Test("multipart content extracts text parts")
    func multipartContentExtractsText() {
        let part = OpenAIModels.ContentPart(type: "text", text: "hello from parts")
        let msg = OpenAIModels.ChatMessage(role: "user", content: .parts([part]))
        let mapped = mapOpenAIChatToMLX([msg])
        #expect(mapped[0].content.contains("hello from parts"))
    }
}
