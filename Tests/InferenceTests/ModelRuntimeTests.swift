import Foundation
@testable import Inference
import LLMServerModels
import Testing

private actor StubBackend: GenerationBackend {
    var events: [ModelRuntimeEvent] = []

    nonisolated func generate(
        requestId: String, modelPath: String, modelName: String,
        messages: [OpenAIModels.ChatMessage], parameters: GenerationParameters,
        stopSequences: [String], tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

private actor EventStubBackend: GenerationBackend {
    let eventsToEmit: [ModelRuntimeEvent]

    init(events: [ModelRuntimeEvent]) {
        eventsToEmit = events
    }

    nonisolated func generate(
        requestId: String, modelPath: String, modelName: String,
        messages: [OpenAIModels.ChatMessage], parameters: GenerationParameters,
        stopSequences: [String], tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        let events = eventsToEmit
        return AsyncThrowingStream { continuation in
            for event in events {
                continuation.yield(event)
            }
            continuation.finish()
        }
    }
}

struct ModelRuntimeTests {
    @Test("vision model detection checks config hints")
    func detectsVisionModel() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let config = #"{"architectures":["Qwen3_5ForConditionalGeneration"],"vision_config":{}}"#
        try config.write(to: directory.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        #expect(ModelRuntime.isVisionModel(at: directory))
    }

    @Test("non vision model detection returns false")
    func detectsTextOnlyModel() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let config = #"{"architectures":["Phi3ForCausalLM"]}"#
        try config.write(to: directory.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        #expect(!ModelRuntime.isVisionModel(at: directory))
    }

    @Test("vision model detection checks image token hint")
    func detectsVisionModelFromImageToken() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let config = #"{"architectures":["SomeTextModel"],"image_token_id":123}"#
        try config.write(to: directory.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        #expect(ModelRuntime.isVisionModel(at: directory))
    }

    @Test("chat mapping preserves tool call transcript markers")
    func chatMappingPreservesToolTranscript() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(
                role: "assistant",
                content: .text(""),
                toolCalls: [
                    .init(id: "call_1", function: .init(name: "lookup_weather", arguments: #"{"city":"SF"}"#))
                ]
            ),
            .init(role: "tool", content: .text("sunny"), toolCallId: "call_1")
        ]

        let mapped = ModelRuntime.mapOpenAIChatToMLX(messages)
        #expect(mapped.count == 2)
        #expect(mapped[0].content.contains("<tool_calls>") == true)
        #expect(mapped[0].content.contains("lookup_weather") == true)
        #expect(mapped[1].content.contains("<tool_call_id>call_1</tool_call_id>") == true)
    }

    @Test("cacheLimitForLoad returns min of model size and system max")
    func cacheLimitForLoad() {
        let smallModel: Int64 = 2 * 1024 * 1024 * 1024
        let largeSystem = 8 * 1024 * 1024 * 1024
        #expect(ModelRuntime.cacheLimitForLoad(weightsSizeBytes: smallModel, systemMax: largeSystem) == Int(smallModel))

        let largeModel: Int64 = 16 * 1024 * 1024 * 1024
        let smallSystem = 4 * 1024 * 1024 * 1024
        #expect(ModelRuntime.cacheLimitForLoad(weightsSizeBytes: largeModel, systemMax: smallSystem) == smallSystem)
    }

    @Test("prepareForModelSwitch is safe across sequential model names")
    func prepareForModelSwitchIsSafe() async {
        let runtime = ModelRuntime(generationBackend: StubBackend())
        await runtime.prepareForModelSwitch(to: "model-a")
        await runtime.prepareForModelSwitch(to: "model-b")
        await runtime.prepareForModelSwitch(to: "model-b")
        await runtime.prepareForModelSwitch(to: "model-c")
    }

    @Test("init stores injected idleTimeoutSeconds and maxCachedModels")
    func initStoresConfigValues() async {
        let runtime = ModelRuntime(generationBackend: StubBackend(), idleTimeoutSeconds: 300, maxCachedModels: 4)
        let timeout = await runtime._testIdleTimeoutSeconds()
        let maxCached = await runtime._testMaxCachedModels()
        #expect(timeout == 300)
        #expect(maxCached == 4)
    }

    @Test("default init uses zero idle timeout and one max cached model")
    func defaultInitValues() async {
        let runtime = ModelRuntime(generationBackend: StubBackend())
        let timeout = await runtime._testIdleTimeoutSeconds()
        let maxCached = await runtime._testMaxCachedModels()
        #expect(timeout == 0)
        #expect(maxCached == 1)
    }

    @Test("prepareForModelSwitch evicts LRU models to stay within maxCachedModels")
    func lruEvictionOnModelSwitch() async {
        let runtime = ModelRuntime(generationBackend: StubBackend(), maxCachedModels: 2)
        await runtime.unloadModel(name: "a")
        await runtime.unloadModel(name: "b")
        await runtime.unloadModel(name: "c")

        let cachedNames = await runtime._testCachedModelNames()
        #expect(cachedNames.isEmpty)

        await runtime.prepareForModelSwitch(to: "c")
        let afterSwitch = await runtime._testCachedModelNames()
        #expect(afterSwitch.isEmpty)
    }

    @Test("unloadModel removes lastUsedAt entry")
    func unloadModelClearsLastUsedAt() async {
        let runtime = ModelRuntime(generationBackend: StubBackend(), idleTimeoutSeconds: 10)
        let before = await runtime._testLastUsedAt(for: "model-x")
        #expect(before == nil)
        await runtime.unloadModel(name: "model-x")
        let after = await runtime._testLastUsedAt(for: "model-x")
        #expect(after == nil)
    }

    @Test("no idle eviction task is created when idleTimeoutSeconds is zero")
    func noIdleEvictionTaskWhenTimeoutDisabled() async {
        let runtime = ModelRuntime(generationBackend: StubBackend(), idleTimeoutSeconds: 0)
        let hasTask = await runtime._testHasIdleEvictionTask(for: "model-y")
        #expect(!hasTask)
    }

    @Test("reasoning event case exists and is equatable")
    func reasoningEventEquatable() {
        let a = ModelRuntimeEvent.reasoning("hello")
        let b = ModelRuntimeEvent.reasoning("hello")
        let c = ModelRuntimeEvent.reasoning("other")
        #expect(a == b)
        #expect(a != c)
    }

    @Test("reasoning event is distinct from tokens event")
    func reasoningEventDistinctFromTokens() {
        let r = ModelRuntimeEvent.reasoning("x")
        let t = ModelRuntimeEvent.tokens("x")
        #expect(r != t)
    }

    @Test("streamEventsWithTools preserves reasoning and tokens events")
    func streamEventsPreservesReasoningAndTokens() async throws {
        let backend = EventStubBackend(events: [
            .reasoning("because"),
            .tokens("answer")
        ])
        let runtime = ModelRuntime(generationBackend: backend)
        let stream = try await runtime.streamEventsWithTools(
            modelPath: "/fake",
            modelName: "m",
            messages: [],
            generation: GenerationParameters(temperature: nil, maxTokens: 100),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        var events: [ModelRuntimeEvent] = []
        for try await event in stream {
            events.append(event)
        }
        #expect(events == [.reasoning("because"), .tokens("answer")])
    }

    @Test("streamWithTools flattens only tokens and drops reasoning")
    func streamWithToolsFlattensTokensDropsReasoning() async throws {
        let backend = EventStubBackend(events: [
            .reasoning("because"),
            .tokens("answer")
        ])
        let runtime = ModelRuntime(generationBackend: backend)
        let stream = try await runtime.streamWithTools(
            modelPath: "/fake",
            modelName: "m",
            messages: [],
            generation: GenerationParameters(temperature: nil, maxTokens: 100),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        var text = ""
        for try await chunk in stream {
            text += chunk
        }
        #expect(text == "answer")
    }

    @Test("streamEventsWithTools preserves toolInvocation event")
    func streamEventsPreservesToolInvocation() async throws {
        let backend = EventStubBackend(events: [
            .toolInvocation(name: "lookup", argsJSON: #"{"q":"hi"}"#)
        ])
        let runtime = ModelRuntime(generationBackend: backend)
        let stream = try await runtime.streamEventsWithTools(
            modelPath: "/fake",
            modelName: "m",
            messages: [],
            generation: GenerationParameters(temperature: nil, maxTokens: 100),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        var events: [ModelRuntimeEvent] = []
        for try await event in stream {
            events.append(event)
        }
        #expect(events == [.toolInvocation(name: "lookup", argsJSON: #"{"q":"hi"}"#)])
    }

    @Test("respondWithTools returns only token text, reasoning excluded")
    func respondWithToolsExcludesReasoning() async throws {
        let backend = EventStubBackend(events: [
            .reasoning("deep thought"),
            .tokens("the answer")
        ])
        let runtime = ModelRuntime(generationBackend: backend)
        let result = try await runtime.respondWithTools(
            modelPath: "/fake",
            modelName: "m",
            messages: [],
            generation: GenerationParameters(temperature: nil, maxTokens: 100),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        #expect(result == "the answer")
    }

    @Test("respondWithTools returns empty string for reasoning-only output")
    func respondWithToolsReasoningOnlyIsEmpty() async throws {
        let backend = EventStubBackend(events: [
            .reasoning("only reasoning here")
        ])
        let runtime = ModelRuntime(generationBackend: backend)
        let result = try await runtime.respondWithTools(
            modelPath: "/fake",
            modelName: "m",
            messages: [],
            generation: GenerationParameters(temperature: nil, maxTokens: 100),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        #expect(result.isEmpty)
    }

    @Test("respondWithTools throws on toolInvocation event")
    func respondWithToolsThrowsOnToolInvocation() async throws {
        let backend = EventStubBackend(events: [
            .toolInvocation(name: "search", argsJSON: #"{"q":"x"}"#)
        ])
        let runtime = ModelRuntime(generationBackend: backend)
        do {
            _ = try await runtime.respondWithTools(
                modelPath: "/fake",
                modelName: "m",
                messages: [],
                generation: GenerationParameters(temperature: nil, maxTokens: 100),
                stopSequences: [],
                tools: [],
                toolChoice: nil
            )
            Issue.record("Expected ServiceToolInvocation to be thrown")
        } catch let invocation as ServiceToolInvocation {
            #expect(invocation.toolName == "search")
        }
    }
}
