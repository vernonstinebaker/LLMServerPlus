import Foundation
@testable import Inference
import LLMServerModels
import Testing

private let mlxRuntimeTestsEnabled = ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"

struct VMLXBatchingTests {
    @Test("ModelRuntime direct pass-through when no slot management")
    func directPassThrough() async {
        let backend = RecordingBackend()
        let runtime = ModelRuntime(
            generationBackend: backend,
            maxConcurrentSlots: 4,
            maxQueueDepth: 10
        )
        #expect(await runtime.activeSlotCount() == 0)
        #expect(await runtime.pendingQueueDepth() == 0)
    }

    @Test("ModelRuntime queues requests up to queue depth")
    func queueDepth() async throws {
        let backend = SlowBackend(delay: 0.5)
        let runtime = ModelRuntime(
            generationBackend: backend,
            maxConcurrentSlots: 1,
            maxQueueDepth: 2
        )
        // Fire 3 requests — 1 active, 2 queued, 3rd should throw
        let modelPath = "/tmp/test-model"
        let modelName = "test-model"
        let msg = OpenAIModels.ChatMessage(role: "user", content: .text("hi"))
        _ = Task {
            try? await runtime.streamEventsWithTools(
                modelPath: modelPath,
                modelName: modelName,
                messages: [msg],
                generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                stopSequences: [],
                tools: [],
                toolChoice: .auto
            )
        }
        try await Task.sleep(for: .milliseconds(100))
        _ = Task {
            try? await runtime.streamEventsWithTools(
                modelPath: modelPath,
                modelName: modelName,
                messages: [msg],
                generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                stopSequences: [],
                tools: [],
                toolChoice: .auto
            )
        }
        try await Task.sleep(for: .milliseconds(50))
        _ = Task {
            try? await runtime.streamEventsWithTools(
                modelPath: modelPath,
                modelName: modelName,
                messages: [msg],
                generation: GenerationParameters(temperature: 0.7, maxTokens: 10),
                stopSequences: [],
                tools: [],
                toolChoice: .auto
            )
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await runtime.pendingQueueDepth() <= 2)
        #expect(await runtime.activeSlotCount() <= 1)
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
