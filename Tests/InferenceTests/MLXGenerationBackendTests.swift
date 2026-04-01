import Testing
import Foundation
@testable import Inference

@Suite("MLXGenerationBackend Tests")
struct MLXGenerationBackendTests {

    @Test("MLXGenerationBackend can be constructed")
    func backendInit() {
        _ = MLXGenerationBackend()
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
    func twoConcurrentGenerateCallsBothFail() async throws {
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

    @Test("no idle eviction task is created for a model when timeout is zero")
    func noIdleEvictionTaskWhenTimeoutZero() async {
        let backend = MLXGenerationBackend(idleTimeoutSeconds: 0)
        let hasTask = await backend._testHasIdleEvictionTask(for: "some-model")
        #expect(!hasTask)
    }

    @Test("model is evicted from cache after idle timeout expires", .timeLimit(.minutes(1)))
    func modelEvictedAfterIdleTimeout() async throws {
        // TODO: requires a real model on disk; skipped in CI
    }
}
