import Foundation
@testable import Inference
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
            modelPath: "/nonexistent",
            modelName: "test-model",
            messages: [],
            parameters: GenerationParameters(temperature: nil, maxTokens: 10),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        // If we got here the call returned synchronously (no await)
        _ = stream
    }

    @Test("generate with invalid model path emits an error through the stream")
    func generateInvalidPathEmitsError() async throws {
        let backend = MLXGenerationBackend()
        let stream = backend.generate(
            requestId: "r2",
            modelPath: "/nonexistent/model",
            modelName: "no-model",
            messages: [],
            parameters: GenerationParameters(temperature: nil, maxTokens: 10),
            stopSequences: [],
            tools: [],
            toolChoice: nil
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
            modelPath: "/nonexistent/model",
            modelName: "no-model",
            messages: [],
            parameters: GenerationParameters(temperature: nil, maxTokens: 10),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        let stream2 = backend.generate(
            requestId: "r-concurrent-2",
            modelPath: "/nonexistent/model",
            modelName: "no-model",
            messages: [],
            parameters: GenerationParameters(temperature: nil, maxTokens: 10),
            stopSequences: [],
            tools: [],
            toolChoice: nil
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

    @Test("compiled batch decode stays disabled for multi-slot batch engines")
    func compiledBatchDecodeDisabledForMultiSlotBatchEngines() async {
        let singleSlotBackend = MLXGenerationBackend(maxConcurrentInferenceSlots: 1)
        #expect(await singleSlotBackend._testShouldEnableCompiledBatchDecode())

        let multiSlotBackend = MLXGenerationBackend(maxConcurrentInferenceSlots: 3)
        #expect(await multiSlotBackend._testShouldEnableCompiledBatchDecode() == false)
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
            modelPath: "/nonexistent/model",
            modelName: "no-model",
            messages: [.init(role: "user", content: .text("hi"))],
            parameters: GenerationParameters(temperature: nil, maxTokens: 1),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        do { for try await _ in stream {} } catch {}
        let stats = await backend.prefixCacheStats()
        #expect(stats.misses == 0)
        #expect(stats.hits == 0)
        #expect(stats.sessionCacheMisses == 0)
        #expect(stats.prefixCacheMisses == 0)
    }

    @Test("normalizeGemma4UnifiedConfig rewrites model_type and strips audio_config")
    func normalizeGemma4UnifiedConfigRewrites() throws {
        let input: [String: Any] = [
            "model_type": "gemma4_unified",
            "audio_config": [
                "model_type": "gemma4_unified_audio",
                "rms_norm_eps": 1e-06
            ],
            "text_config": ["model_type": "gemma4_unified_text"],
            "vision_config": ["model_type": "gemma4_unified_vision"],
            "image_token_id": 258_880
        ]
        let output = try #require(
            MLXGenerationBackend.normalizeGemma4UnifiedConfig(input)
        )
        #expect(output["model_type"] as? String == "gemma4")
        #expect(output["audio_config"] == nil)
        #expect(output["text_config"] != nil)
        #expect(output["vision_config"] != nil)
        #expect(output["image_token_id"] as? Int == 258_880)
        #expect(output["vision_soft_tokens_per_image"] as? Int == 280)
        #expect(output["vision_soft_tokens_per_image"] as? Int == 280)
    }

    @Test("normalizeGemma4UnifiedConfig preserves existing vision_soft_tokens_per_image")
    func normalizeGemma4UnifiedConfigPreservesExistingSoftTokens() throws {
        let input: [String: Any] = [
            "model_type": "gemma4_unified",
            "audio_config": ["model_type": "gemma4_unified_audio"],
            "vision_soft_tokens_per_image": 512
        ]
        let output = try #require(
            MLXGenerationBackend.normalizeGemma4UnifiedConfig(input)
        )
        #expect(output["vision_soft_tokens_per_image"] as? Int == 512)
    }

    @Test("normalizeGemma4UnifiedConfig returns nil for non-gemma4_unified model_type")
    func normalizeGemma4UnifiedConfigReturnsNilForOtherTypes() {
        let input: [String: Any] = [
            "model_type": "qwen2",
            "text_config": ["model_type": "qwen2_text"]
        ]
        #expect(MLXGenerationBackend.normalizeGemma4UnifiedConfig(input) == nil)
    }

    @Test("normalizeGemma4UnifiedConfig returns nil when model_type is missing")
    func normalizeGemma4UnifiedConfigReturnsNilWhenMissing() {
        let input: [String: Any] = ["text_config": ["model_type": "gemma4"]]
        #expect(MLXGenerationBackend.normalizeGemma4UnifiedConfig(input) == nil)
    }

    @Test("prepareNormalizedModelDirectory returns temp dir with rewritten config and symlinked weights")
    func prepareNormalizedModelDirectoryRewritesGemma4() throws {
        let baseDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let modelDir = baseDir.appendingPathComponent("model")
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)

        let configData = try JSONSerialization.data(withJSONObject: [
            "model_type": "gemma4_unified",
            "audio_config": ["model_type": "gemma4_unified_audio"],
            "text_config": ["model_type": "gemma4_unified_text"],
            "vision_config": ["model_type": "gemma4_unified_vision"],
            "image_token_id": 258_880
        ])
        try configData.write(to: modelDir.appendingPathComponent("config.json"))
        try Data([0, 1, 2, 3]).write(to: modelDir.appendingPathComponent("weights.safetensors"))
        try Data([5, 6, 7, 8]).write(to: modelDir.appendingPathComponent("tokenizer.json"))

        let result = try #require(
            try MLXGenerationBackend.prepareNormalizedModelDirectory(at: modelDir),
            "Expected rewrite to occur for gemma4_unified"
        )
        defer { try? FileManager.default.removeItem(at: result) }

        #expect(FileManager.default.fileExists(atPath: result.path))
        #expect(result.lastPathComponent.hasPrefix("llmserverplus-normalized-"))

        let rewrittenConfigData = try Data(
            contentsOf: result.appendingPathComponent("config.json")
        )
        let rewritten = try #require(
            try JSONSerialization.jsonObject(with: rewrittenConfigData) as? [String: Any]
        )
        #expect(rewritten["model_type"] as? String == "gemma4")
        #expect(rewritten["audio_config"] == nil)
        #expect(rewritten["text_config"] != nil)
        #expect(rewritten["vision_config"] != nil)

        let weightsLink = result.appendingPathComponent("weights.safetensors")
        #expect(FileManager.default.fileExists(atPath: weightsLink.path))
        let weightsDest = try FileManager.default.destinationOfSymbolicLink(
            atPath: weightsLink.path
        )
        #expect(weightsDest.hasSuffix("model/weights.safetensors"))

        let tokenizerLink = result.appendingPathComponent("tokenizer.json")
        #expect(FileManager.default.fileExists(atPath: tokenizerLink.path))
    }

    @Test("prepareNormalizedModelDirectory returns nil for non-gemma4_unified config")
    func prepareNormalizedModelDirectoryNoOpForOther() throws {
        let baseDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let modelDir = baseDir.appendingPathComponent("model")
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        let configData = try JSONSerialization.data(withJSONObject: ["model_type": "qwen2"])
        try configData.write(to: modelDir.appendingPathComponent("config.json"))

        let result = try MLXGenerationBackend.prepareNormalizedModelDirectory(at: modelDir)
        #expect(result == nil)
    }

    @Test("prepareNormalizedModelDirectory returns nil when config.json is missing")
    func prepareNormalizedModelDirectoryNoOpForMissingConfig() throws {
        let baseDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let modelDir = baseDir.appendingPathComponent("model")
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)

        let result = try MLXGenerationBackend.prepareNormalizedModelDirectory(at: modelDir)
        #expect(result == nil)
    }

    @Test("isGemma4UnifiedModel detects gemma4_unified model_type")
    func isGemma4UnifiedModelDetects() throws {
        let baseDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let modelDir = baseDir.appendingPathComponent("model")
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        let configData = try JSONSerialization.data(withJSONObject: [
            "model_type": "gemma4_unified"
        ])
        try configData.write(to: modelDir.appendingPathComponent("config.json"))

        #expect(MLXGenerationBackend.isGemma4UnifiedModel(at: modelDir))
    }

    @Test("isGemma4UnifiedModel returns false for non-gemma4_unified")
    func isGemma4UnifiedModelRejectsOther() throws {
        let baseDir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let modelDir = baseDir.appendingPathComponent("model")
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        let configData = try JSONSerialization.data(withJSONObject: [
            "model_type": "qwen2"
        ])
        try configData.write(to: modelDir.appendingPathComponent("config.json"))

        #expect(!MLXGenerationBackend.isGemma4UnifiedModel(at: modelDir))
    }

    @Test("ModelLoadError.gemma4UnifiedUnsupported produces actionable message")
    func modelLoadErrorMessageIsActionable() {
        let error = ModelLoadError.gemma4UnifiedUnsupported(modelPath: "/path/to/gemma-4-12B")
        let description = error.errorDescription ?? ""
        #expect(description.contains("gemma4_unified"))
        #expect(description.contains("/path/to/gemma-4-12B"))
        #expect(description.contains("osaurus-ai/vmlx-swift-lm"))
    }

    private static func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("llmserverplus-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true
        )
        return url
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
}
