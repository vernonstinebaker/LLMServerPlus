import Foundation
@testable import Inference
import LLMServerModels
import Testing

@Suite(.serialized)
struct MetalStreamOwnershipTests {
    @Test("two batched Metal requests complete", .timeLimit(.minutes(3)))
    func concurrentRequestsComplete() async throws {
        guard
            ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1",
            let modelPath = ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_MODEL_PATH"] else
        {
            return
        }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend(maxConcurrentInferenceSlots: 2)
        let modelName = "metal-stream-ownership"
        try await backend.preloadModel(at: modelPath, name: modelName)
        defer { Task { await backend.unloadModel(name: modelName) } }

        let messages = [OpenAIModels.ChatMessage(role: "user", content: .text("Reply with OK."))]
        let parameters = GenerationParameters(temperature: 0, maxTokens: 8)

        async let first = consume(backend.generate(
            requestId: "metal-stream-ownership-1",
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            parameters: parameters,
            stopSequences: [],
            tools: [],
            toolChoice: nil
        ))
        async let second = consume(backend.generate(
            requestId: "metal-stream-ownership-2",
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            parameters: parameters,
            stopSequences: [],
            tools: [],
            toolChoice: nil
        ))

        let firstResult = try await first
        let secondResult = try await second
        let results = [firstResult, secondResult]
        #expect(results.allSatisfy { !$0.isEmpty })
    }

    @Test(
        // Full-suite parallelism can stretch this test to several minutes
        // through Metal compiled-trace compile contention (#863 in the lane);
        // solo and paired runs finish in ~2-4 s.
        "two batched Metal requests complete with compiled multi-slot decode",
        .timeLimit(.minutes(10))
    )
    func concurrentRequestsCompleteWithCompiledMultiSlotDecode() async throws {
        guard
            ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1",
            let modelPath = ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_MODEL_PATH"] else
        {
            return
        }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend(
            maxConcurrentInferenceSlots: 2,
            compiledDecodeMultiSlotEnabled: true
        )
        let modelName = "metal-stream-ownership-compiled"
        try await backend.preloadModel(at: modelPath, name: modelName)
        defer { Task { await backend.unloadModel(name: modelName) } }

        let messages = [OpenAIModels.ChatMessage(role: "user", content: .text("Reply with OK."))]
        let parameters = GenerationParameters(temperature: 0, maxTokens: 8)

        async let first = consume(backend.generate(
            requestId: "metal-stream-ownership-compiled-1",
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            parameters: parameters,
            stopSequences: [],
            tools: [],
            toolChoice: nil
        ))
        async let second = consume(backend.generate(
            requestId: "metal-stream-ownership-compiled-2",
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            parameters: parameters,
            stopSequences: [],
            tools: [],
            toolChoice: nil
        ))

        let firstResult = try await first
        let secondResult = try await second
        let results = [firstResult, secondResult]
        #expect(results.allSatisfy { !$0.isEmpty })
    }

    private func consume(
        _ stream: AsyncThrowingStream<ModelRuntimeEvent, Error>
    ) async throws -> [ModelRuntimeEvent] {
        var events: [ModelRuntimeEvent] = []
        for try await event in stream {
            events.append(event)
        }
        return events
    }
}
