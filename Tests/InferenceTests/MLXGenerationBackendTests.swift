import Foundation
@testable import Inference
import LLMServerModels
import Testing

struct MLXGenerationBackendTests {
    @Test("MLXGenerationBackend can be constructed")
    func backendInit() {
        _ = MLXGenerationBackend()
    }

    @Test("MLXGenerationBackend defaults to scoped new stream mode")
    func defaultStreamMode() {
        let backend = MLXGenerationBackend()
        #expect(backend.streamMode == .scopedNewStream)
    }

    @Test("MLXGenerationBackend stores selected stream mode")
    func storesSelectedStreamMode() {
        let backend = MLXGenerationBackend(streamMode: .threadDefaultStream)
        #expect(backend.streamMode == .threadDefaultStream)
    }

    @Test("generate returns a stream without blocking the caller")
    func generateReturnsStreamImmediately() {
        let backend = MLXGenerationBackend()
        // generate is nonisolated and non-async — call without await and confirm it compiles
        let stream: AsyncThrowingStream<ModelRuntimeEvent, Error> = backend.generate(
            requestId: "r1",
            request: GenerationRequest(
                modelPath: "/nonexistent",
                modelName: "test-model",
                messages: [],
                generation: GenerationParameters(temperature: nil, maxTokens: 10)
            )
        )
        // If we got here the call returned synchronously (no await)
        _ = stream
    }

    @Test("generate with invalid model path emits an error through the stream")
    func generateInvalidPathEmitsError() async throws {
        let backend = MLXGenerationBackend()
        let stream = backend.generate(
            requestId: "r2",
            request: GenerationRequest(
                modelPath: "/nonexistent/model",
                modelName: "no-model",
                messages: [],
                generation: GenerationParameters(temperature: nil, maxTokens: 10)
            )
        )
        var threw = false
        do {
            for try await _ in stream {}
        } catch {
            threw = true
        }
        #expect(threw, "Expected error for invalid model path")
    }

    @Test("two concurrent generate calls with invalid paths both fail independently")
    func twoConcurrentGenerateCallsBothFail() async {
        let backend = MLXGenerationBackend()

        let stream1 = backend.generate(
            requestId: "r-concurrent-1",
            request: GenerationRequest(
                modelPath: "/nonexistent/model",
                modelName: "no-model",
                messages: [],
                generation: GenerationParameters(temperature: nil, maxTokens: 10)
            )
        )
        let stream2 = backend.generate(
            requestId: "r-concurrent-2",
            request: GenerationRequest(
                modelPath: "/nonexistent/model",
                modelName: "no-model",
                messages: [],
                generation: GenerationParameters(temperature: nil, maxTokens: 10)
            )
        )

        async let result1: Bool = {
            var threw = false
            do { for try await _ in stream1 {} } catch { threw = true }
            return threw
        }()
        async let result2: Bool = {
            var threw = false
            do { for try await _ in stream2 {} } catch { threw = true }
            return threw
        }()

        let (r1, r2) = await (result1, result2)
        #expect(r1, "First concurrent call should have thrown")
        #expect(r2, "Second concurrent call should have thrown")
    }

    @Test("model cache is empty after init")
    func modelCacheEmptyAfterInit() async {
        let backend = MLXGenerationBackend()
        let names = await backend._testCachedModelNames()
        #expect(names.isEmpty)
    }

    @Test("activeModelCount is zero when no models are loaded")
    func activeModelCountZeroOnInit() async {
        let backend = MLXGenerationBackend()
        let count = await backend._testActiveModelCount()
        #expect(count == 0)
    }

    @Test("idleTimeoutSeconds is stored on init")
    func storesIdleTimeoutSeconds() async {
        let backend = MLXGenerationBackend(idleTimeoutSeconds: 30)
        let stored = await backend._testIdleTimeoutSeconds()
        #expect(stored == 30)
    }

    @Test("maxConcurrentInferenceSlots is stored on init")
    func storesMaxConcurrentInferenceSlots() async {
        let backend = MLXGenerationBackend(maxConcurrentInferenceSlots: 4)
        let stored = await backend._testMaxConcurrentInferenceSlots()
        #expect(stored == 4)
    }

    @Test("compiled batch decode stays disabled by default for multi-slot batch engines")
    func compiledBatchDecodeDisabledForMultiSlotBatchEngines() async {
        let singleSlotBackend = MLXGenerationBackend(maxConcurrentInferenceSlots: 1)
        #expect(await singleSlotBackend._testShouldEnableCompiledBatchDecode())

        let multiSlotBackend = MLXGenerationBackend(maxConcurrentInferenceSlots: 3)
        #expect(await multiSlotBackend._testShouldEnableCompiledBatchDecode() == false)
    }

    @Test("compiled batch decode opt-in enables multi-slot compiled decode")
    func compiledBatchDecodeMultiSlotOptIn() async {
        let optedInMultiSlot = MLXGenerationBackend(
            maxConcurrentInferenceSlots: 3,
            compiledDecodeMultiSlotEnabled: true
        )
        #expect(await optedInMultiSlot._testShouldEnableCompiledBatchDecode())

        let optedInSingleSlot = MLXGenerationBackend(
            maxConcurrentInferenceSlots: 1,
            compiledDecodeMultiSlotEnabled: true
        )
        #expect(await optedInSingleSlot._testShouldEnableCompiledBatchDecode())

        let defaultMultiSlot = MLXGenerationBackend(maxConcurrentInferenceSlots: 3)
        #expect(await !defaultMultiSlot._testShouldEnableCompiledBatchDecode())
    }

    @Test("plain AR uses BatchEngine while speculative and thinking strategies use direct dispatch")
    func batchEngineRoutingCharacterization() {
        // Plain AR — no strategy, no thinking budget — takes the BatchEngine
        // path at any slot count (the engine is created with
        // maxBatchSize = maxConcurrentInferenceSlots).
        #expect(
            !MLXGenerationBackend.routesToDirectGeneration(
                draftStrategy: nil,
                thinkingBudgetTokens: nil
            )
        )
        #expect(
            !MLXGenerationBackend.routesToDirectGeneration(
                draftStrategy: .autoregressive(numDraftTokens: 4),
                thinkingBudgetTokens: nil
            )
        )
        // Block-diffusion strategies require the strategy-aware direct
        // generation overload. The BatchEngine setup path constructs a plain
        // TokenIterator and would otherwise discard their draft strategy.
        #expect(
            MLXGenerationBackend.routesToDirectGeneration(
                draftStrategy: .dflash(blockSize: 4),
                thinkingBudgetTokens: nil
            )
        )
        #expect(
            MLXGenerationBackend.routesToDirectGeneration(
                draftStrategy: .ddtree(branchingBudget: 8, blockSize: 4),
                thinkingBudgetTokens: nil
            )
        )
        // DFlash 2 owns the target's cache across a verify cycle (like MTP)
        // and is exclusive: it bypasses the BatchEngine via generateDirect.
        #expect(
            MLXGenerationBackend.routesToDirectGeneration(
                draftStrategy: .dflash2(drafterPath: "/tmp/drafter", blockSize: 8),
                thinkingBudgetTokens: nil
            )
        )
        // MTP and thinking budgets bypass the BatchEngine via generateDirect.
        #expect(
            MLXGenerationBackend.routesToDirectGeneration(
                draftStrategy: .mtp(blockSize: 4),
                thinkingBudgetTokens: nil
            )
        )
        #expect(
            MLXGenerationBackend.routesToDirectGeneration(
                draftStrategy: nil,
                thinkingBudgetTokens: 512
            )
        )
        #expect(
            MLXGenerationBackend.routesToDirectGeneration(
                draftStrategy: .mtp(blockSize: 4),
                thinkingBudgetTokens: 512
            )
        )
    }

    @Test("prompt above the configured KV cache limit is rejected before native prefill")
    func promptAboveKVCacheLimitIsRejected() {
        do {
            try MLXGenerationBackend.validatePromptTokenCount(16385, maxKVSize: 16384)
            Issue.record("Expected a prompt limit error")
        } catch {
            #expect(error.localizedDescription.contains("16385 tokens"))
            #expect(error.localizedDescription.contains("16384"))
        }
        #expect(throws: Never.self) {
            try MLXGenerationBackend.validatePromptTokenCount(16384, maxKVSize: 16384)
        }
        #expect(throws: Never.self) {
            try MLXGenerationBackend.validatePromptTokenCount(262_144, maxKVSize: nil)
        }
    }

    @Test("no idle eviction task is created for a model when timeout is zero")
    func noIdleEvictionTaskWhenTimeoutZero() async {
        let backend = MLXGenerationBackend(idleTimeoutSeconds: 0)
        let hasTask = await backend._testHasIdleEvictionTask(for: "some-model")
        #expect(!hasTask)
    }

    @Test("model is evicted from cache after idle timeout expires", .timeLimit(.minutes(1)))
    func modelEvictedAfterIdleTimeout() async throws {
        guard
            ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1",
            let modelPath = ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_MODEL_PATH"] else { return }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend(idleTimeoutSeconds: 1)
        try await backend.preloadModel(at: modelPath, name: "test-model")

        let cachedBefore = await backend._testCachedModelNames()
        #expect(cachedBefore.contains("test-model"), "Model should be in cache after generation")
        #expect(await backend._testHasIdleEvictionTask(for: "test-model"), "Idle eviction task should be scheduled")

        try await Task.sleep(for: .seconds(2))

        let cachedAfter = await backend._testCachedModelNames()
        #expect(!cachedAfter.contains("test-model"), "Model should have been evicted after idle timeout")
        #expect(
            await !(backend._testHasIdleEvictionTask(for: "test-model")),
            "Idle eviction task should be gone after eviction"
        )
    }

    @Test(
        "DFlash2 smoke: greedy output tracks plain decode (quantized tolerance)",
        .timeLimit(.minutes(10))
    )
    func dflash2LosslessSmoke() async throws {
        guard
            ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1",
            let modelPath = ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_MODEL_PATH"],
            let drafterPath = ProcessInfo.processInfo.environment[
                "LLMSERVERPLUS_TEST_DFLASH2_DRAFTER_PATH"
            ] else { return }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let prompt = "Write a one-paragraph explanation of how a KV cache speeds up transformer decoding."
        let messages = [OpenAIModels.ChatMessage(role: "user", content: .text(prompt))]

        func decode(_ parameters: GenerationParameters) async throws -> String {
            let backend = MLXGenerationBackend(maxConcurrentInferenceSlots: 1)
            let modelName = "dflash2-smoke-target"
            try await backend.preloadModel(at: modelPath, name: modelName)
            defer { Task { await backend.unloadModel(name: modelName) } }
            let stream = backend.generate(
                requestId: "dflash2-smoke",
                request: GenerationRequest(
                    modelPath: modelPath,
                    modelName: modelName,
                    messages: messages,
                    generation: parameters
                )
            )
            var text = ""
            for try await event in stream {
                if case let .tokens(chunk) = event {
                    text += chunk
                }
            }
            return text
        }

        let plain = try await decode(
            GenerationParameters(temperature: 0, maxTokens: 96)
        )
        #expect(!plain.isEmpty)
        let speculated = try await decode(
            GenerationParameters(
                temperature: 0, maxTokens: 96,
                draftModelPath: drafterPath,
                draftStrategy: .dflash2(drafterPath: drafterPath, blockSize: 8)
            )
        )
        #expect(!speculated.isEmpty)
        // Greedy DFlash 2 is lossless on bf16 targets; on 4-bit quants the
        // verify-vs-decode rounding flips greedy near-ties (documented in
        // docs/dflash2-design-notes.md), so the gate is long-prefix tracking
        // plus a length band, not byte equality. Strict equality belongs on a
        // bf16 pair. A common prefix near zero is the signature of the
        // leading-token bug this gate exists to catch.
        let common = zip(plain, speculated).prefix(while: { $0 == $1 }).count
        let shorter = min(plain.count, speculated.count)
        // 64-char floor catches gross corruption (the leading-token bug had a
        // zero-char common prefix); quantized near-tie flips past that are
        // expected and documented.
        #expect(
            common >= 64,
            "DFlash 2 diverged from plain decode too early: common prefix \(common) chars"
        )
        #expect(
            abs(plain.count - speculated.count) <= max(64, shorter / 3),
            "DFlash 2 output length diverged from plain decode: \(plain.count) vs \(speculated.count) chars"
        )
    }

    @Test("prefixCacheStats() starts at zero")
    func prefixCacheStatsZeroOnInit() async {
        let backend = MLXGenerationBackend()
        let stats = await backend.prefixCacheStats()
        #expect(stats.hits == 0)
        #expect(stats.misses == 0)
        #expect(stats.warmups == 0)
        #expect(stats.invalidations == 0)
        #expect(stats.sessionCacheHits == 0)
        #expect(stats.sessionCacheMisses == 0)
        #expect(stats.prefixCacheHits == 0)
        #expect(stats.prefixCacheMisses == 0)
    }

    @Test("prefixCacheStats() remains zero when model load fails")
    func prefixCacheStatsRemainsZeroOnLoadFailure() async throws {
        let backend = MLXGenerationBackend()
        let stream = backend.generate(
            requestId: "miss-test",
            request: GenerationRequest(
                modelPath: "/nonexistent/model",
                modelName: "no-model",
                messages: [.init(role: "user", content: .text("hi"))],
                generation: GenerationParameters(temperature: nil, maxTokens: 1)
            )
        )
        do {
            for try await _ in stream {}
        } catch {
            // Expected load failure for nonexistent path; verify cache stats below.
        }
        let stats = await backend.prefixCacheStats()
        #expect(stats.misses == 0)
        #expect(stats.hits == 0)
        #expect(stats.sessionCacheMisses == 0)
        #expect(stats.prefixCacheMisses == 0)
    }

    @Test("Gemma4 unified model loads with upstream vMLX", .timeLimit(.minutes(5)))
    func gemma4UnifiedModelLoads() async throws {
        guard ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1" else {
            return
        }

        let modelPath = "/path/to/models/mlx-community/gemma-4-12B-it-8bit"
        guard FileManager.default.fileExists(atPath: modelPath) else {
            // The checkpoint is host model-management state: skip when the
            // library slim-down removes it rather than failing the gate.
            return
        }
        try #require(FileManager.default.fileExists(atPath: modelPath))

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend()
        let modelName = "mlx-community/gemma-4-12B-it-8bit"
        try await backend.preloadModel(at: modelPath, name: modelName)

        #expect(await backend._testCachedModelNames().contains(modelName))
    }

    @Test("prefixCacheStats() does not expose synthetic counters")
    func prefixCacheStatsDoesNotExposeSyntheticCountors() async {
        let backend = MLXGenerationBackend()

        let stats = await backend.prefixCacheStats()
        #expect(stats.hits == 0)
        #expect(stats.misses == 0)
        #expect(stats.sessionCacheHits == 0)
        #expect(stats.sessionCacheMisses == 0)
        #expect(stats.prefixCacheHits == 0)
        #expect(stats.prefixCacheMisses == 0)
    }

    @Test("resolveGenerationParameters hashes system and tools without tokenizing messages")
    func resolveGenerationParametersSkipsTokenization() async {
        let policy = PrefixCachePolicy(maxPrefixCachesPerModel: 2, maxPrefixKeyTokens: 512)
        let backend = MLXGenerationBackend(prefixCachePolicy: policy)
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("Be concise.")),
            .init(role: "user", content: .text("Hello"))
        ]
        let tools = [OpenAIModels.ToolDefinition(function: .init(name: "lookup"))]
        let resolved = await backend.resolveGenerationParameters(
            GenerationParameters(temperature: 0, maxTokens: 16),
            messages: messages,
            tools: tools
        )
        let expected = PrefixCacheKeyBuilder.cacheKey(
            systemContent: "Be concise.",
            toolNames: ["lookup"],
            prefixTokens: [],
            policy: policy
        )
        #expect(resolved.cacheHint == expected)

        let explicit = await backend.resolveGenerationParameters(
            GenerationParameters(temperature: 0, maxTokens: 16, cacheHint: "caller-hint"),
            messages: messages,
            tools: tools
        )
        #expect(explicit.cacheHint == "caller-hint")
    }
}
