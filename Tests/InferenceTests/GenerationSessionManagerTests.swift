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

/// Captures the `GenerationParameters` passed to `generate` and immediately finishes the stream.
/// Use `capturedParameters()` to await the value in tests.
private actor CapturingBackend: GenerationBackend {
    private var continuation: CheckedContinuation<GenerationParameters, Never>?
    private var captured: GenerationParameters?

    func capturedParameters() async -> GenerationParameters {
        if let already = captured {
            return already
        }
        return await withCheckedContinuation { cont in
            continuation = cont
        }
    }

    nonisolated func generate(
        requestId: String, modelPath: String, modelName: String,
        messages: [OpenAIModels.ChatMessage], parameters: GenerationParameters,
        stopSequences: [String], tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        Task { await self.store(parameters) }
        return AsyncThrowingStream { $0.finish() }
    }

    private func store(_ parameters: GenerationParameters) {
        captured = parameters
        continuation?.resume(returning: parameters)
        continuation = nil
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

struct GenerationSessionManagerTests {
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

        // Real vision models must also have a complete preprocessor
        let preproc = #"{"image_mean":[0.5,0.5,0.5]}"#
        try preproc.write(
            to: directory.appendingPathComponent("preprocessor_config.json"),
            atomically: true,
            encoding: .utf8
        )

        #expect(isVisionModel(at: directory))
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

        #expect(!isVisionModel(at: directory))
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

        let preproc = #"{"image_mean":[0.5,0.5,0.5]}"#
        try preproc.write(
            to: directory.appendingPathComponent("preprocessor_config.json"),
            atomically: true,
            encoding: .utf8
        )

        #expect(isVisionModel(at: directory))
    }

    @Test("vision model detection accepts JSON5 config")
    func detectsVisionModelFromJSON5Config() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let config = #"""
        {
            // comment should be accepted by JSON5 parser
            architectures: ["Qwen3_5ForConditionalGeneration"],
            vision_config: {},
        }
        """#
        try config.write(to: directory.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        let preproc = #"{"image_mean":[0.5,0.5,0.5]}"#
        try preproc.write(
            to: directory.appendingPathComponent("preprocessor_config.json"),
            atomically: true,
            encoding: .utf8
        )

        #expect(isVisionModel(at: directory))
    }

    @Test("qwen3 text model without preprocessor_config is treated as text-only")
    func qwen3TextModelNotVision() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        // unsolth/Qwen3.6 style: config.json has no vision keys, no preprocessor_config.json
        let config = #"{"architectures":["Qwen3ForCausalLM"]}"#
        try config.write(to: directory.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        #expect(!isVisionModel(at: directory))
    }

    @Test("vision model detection accepts processor_config.json with image_mean")
    func detectsVisionModelFromProcessorConfig() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let config = #"{"architectures":["Gemma4UnifiedForConditionalGeneration"],"model_type":"gemma4_unified","image_token_id":258880}"#
        try config.write(to: directory.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        // Newer HF bundles (gemma-4 etc.) ship processor_config.json with
        // image_mean nested under image_processor, no preprocessor_config.json
        let processor = #"{"image_processor":{"image_mean":[0.0,0.0,0.0]},"processor_class":"Gemma4UnifiedProcessor"}"#
        try processor.write(
            to: directory.appendingPathComponent("processor_config.json"),
            atomically: true,
            encoding: .utf8
        )

        #expect(isVisionModel(at: directory))
    }

    @Test("vision model detection accepts top-level image_mean in processor_config.json")
    func detectsVisionModelFromProcessorConfigTopLevel() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let config = #"{"architectures":["SomeVision"],"image_token_id":42}"#
        try config.write(to: directory.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        let processor = #"{"image_mean":[0.5,0.5,0.5]}"#
        try processor.write(
            to: directory.appendingPathComponent("processor_config.json"),
            atomically: true,
            encoding: .utf8
        )

        #expect(isVisionModel(at: directory))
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

        let mapped = mapOpenAIChatToMLX(messages)
        #expect(mapped.count == 2)
        #expect(mapped[0].content.contains("<tool_calls>") == true)
        #expect(mapped[0].content.contains("lookup_weather") == true)
        #expect(mapped[1].content.contains("<tool_call_id>call_1</tool_call_id>") == true)
    }

    @Test("chat mapping copies video_url parts into MLX UserInput videos")
    func chatMappingCopiesVideoSources() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(
                role: "user",
                content: .parts([
                    .init(type: "text", text: "what happens in this clip?"),
                    .init(
                        type: "video_url",
                        videoUrl: .init(url: "https://example.com/clip.mp4")
                    )
                ])
            )
        ]

        let mapped = mapOpenAIChatToMLX(messages)
        #expect(mapped.count == 1)
        #expect(mapped[0].videos.count == 1)
        guard case let .url(url) = mapped[0].videos[0].source else {
            Issue.record("Expected a URL video source")
            return
        }
        #expect(url.absoluteString == "https://example.com/clip.mp4")
    }

    @Test("cacheLimitForLoad returns min of model size and system max")
    func cacheLimitForLoadTest() {
        let smallModel: Int64 = 2 * 1024 * 1024 * 1024
        let largeSystem = 8 * 1024 * 1024 * 1024
        #expect(cacheLimitForLoad(weightsSizeBytes: smallModel, systemMax: largeSystem) == Int(smallModel))

        let largeModel: Int64 = 16 * 1024 * 1024 * 1024
        let smallSystem = 4 * 1024 * 1024 * 1024
        #expect(cacheLimitForLoad(weightsSizeBytes: largeModel, systemMax: smallSystem) == smallSystem)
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
        let runtime = GenerationSessionManager(generationBackend: backend)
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
        #expect(events == [.scheduling(queueWaitMs: 0), .reasoning("because"), .tokens("answer")])
    }

    @Test("streamWithTools flattens only tokens and drops reasoning")
    func streamWithToolsFlattensTokensDropsReasoning() async throws {
        let backend = EventStubBackend(events: [
            .reasoning("because"),
            .tokens("answer")
        ])
        let runtime = GenerationSessionManager(generationBackend: backend)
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
        let runtime = GenerationSessionManager(generationBackend: backend)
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
        #expect(events == [.scheduling(queueWaitMs: 0), .toolInvocation(name: "lookup", argsJSON: #"{"q":"hi"}"#)])
    }

    @Test("respondWithTools returns only token text, reasoning excluded")
    func respondWithToolsExcludesReasoning() async throws {
        let backend = EventStubBackend(events: [
            .reasoning("deep thought"),
            .tokens("the answer")
        ])
        let runtime = GenerationSessionManager(generationBackend: backend)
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
        let runtime = GenerationSessionManager(generationBackend: backend)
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
        let runtime = GenerationSessionManager(generationBackend: backend)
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

    @Test("respondWithTools throws multiple tool invocations together")
    func respondWithToolsThrowsMultipleToolInvocations() async throws {
        let backend = EventStubBackend(events: [
            .toolInvocation(name: "search", argsJSON: #"{"q":"x"}"#),
            .toolInvocation(name: "lookup_weather", argsJSON: #"{"city":"SF"}"#)
        ])
        let runtime = GenerationSessionManager(generationBackend: backend)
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
            #expect(invocation.toolInvocations?.count == 2)
            #expect(invocation.toolInvocations?.map(\.toolName) == ["search", "lookup_weather"])
        }
    }

    // MARK: - enableThinking propagation through dispatchSlot ephemeral copy

    @Test("dispatchSlot preserves enableThinking: false through ephemeral session path")
    func dispatchSlotPreservesEnableThinkingFalse() async throws {
        let backend = CapturingBackend()
        let runtime = GenerationSessionManager(generationBackend: backend)

        // No sessionId → dispatchSlot creates ephemeral GenerationParameters copy
        let stream = try await runtime.streamEventsWithTools(
            modelPath: "/fake",
            modelName: "m",
            messages: [],
            generation: GenerationParameters(temperature: nil, maxTokens: 10, enableThinking: false),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        // Drain stream so generate() is actually called
        for try await _ in stream {}

        let captured = await backend.capturedParameters()
        #expect(captured.enableThinking == false)
        // Ephemeral path must also have assigned a non-nil sessionId
        #expect(captured.sessionId != nil)
    }

    @Test("ephemeral session copy carries clientSessionId and user for implicit keys")
    func ephemeralCopyCarriesClientSessionIdentity() async throws {
        let backend = CapturingBackend()
        let runtime = GenerationSessionManager(generationBackend: backend)

        let stream = try await runtime.streamEventsWithTools(
            modelPath: "/fake",
            modelName: "m",
            messages: [],
            generation: GenerationParameters(
                temperature: nil,
                maxTokens: 10,
                clientSessionId: nil,
                user: "miner1"
            ),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        for try await _ in stream {}

        let captured = await backend.capturedParameters()
        #expect(captured.sessionId != nil, "an ephemeral id is still minted")
        #expect(captured.user == "miner1", "the user field survives the queueing layer")
        #expect(captured.clientSessionId == nil, "the raw client value stays untouched")

        let flagBackend = CapturingBackend()
        let flagRuntime = GenerationSessionManager(generationBackend: flagBackend)
        let flagged = try await flagRuntime.streamEventsWithTools(
            modelPath: "/fake",
            modelName: "m",
            messages: [],
            generation: GenerationParameters(
                temperature: nil,
                maxTokens: 10,
                draftStrategy: .mtp(blockSize: 4),
                draftStrategyFromProfile: true
            ),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        for try await _ in flagged {}

        let flagCaptured = await flagBackend.capturedParameters()
        #expect(flagCaptured.draftStrategy == .mtp(blockSize: 4), "the profile-resolved strategy survives")
        #expect(
            flagCaptured.draftStrategyFromProfile == true,
            "the profile-resolution marker survives the queueing layer"
        )

        let explicitBackend = CapturingBackend()
        let explicitRuntime = GenerationSessionManager(generationBackend: explicitBackend)
        let explicit = try await explicitRuntime.streamEventsWithTools(
            modelPath: "/fake",
            modelName: "m",
            messages: [],
            generation: GenerationParameters(
                temperature: nil,
                maxTokens: 10,
                sessionId: "agent-miner1",
                clientSessionId: "agent-miner1",
                user: "miner1"
            ),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        for try await _ in explicit {}

        let explicitCaptured = await explicitBackend.capturedParameters()
        #expect(explicitCaptured.sessionId == "agent-miner1")
        #expect(explicitCaptured.clientSessionId == "agent-miner1")
        #expect(explicitCaptured.user == "miner1")
    }

    @Test("dispatchSlot preserves enableThinking: true through ephemeral session path")
    func dispatchSlotPreservesEnableThinkingTrue() async throws {
        let backend = CapturingBackend()
        let runtime = GenerationSessionManager(generationBackend: backend)

        let stream = try await runtime.streamEventsWithTools(
            modelPath: "/fake",
            modelName: "m",
            messages: [],
            generation: GenerationParameters(temperature: nil, maxTokens: 10, enableThinking: true),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        for try await _ in stream {}

        let captured = await backend.capturedParameters()
        #expect(captured.enableThinking == true)
        #expect(captured.sessionId != nil)
    }

    @Test("dispatchSlot preserves enableThinking: nil through ephemeral session path")
    func dispatchSlotPreservesEnableThinkingNil() async throws {
        let backend = CapturingBackend()
        let runtime = GenerationSessionManager(generationBackend: backend)

        let stream = try await runtime.streamEventsWithTools(
            modelPath: "/fake",
            modelName: "m",
            messages: [],
            generation: GenerationParameters(temperature: nil, maxTokens: 10, enableThinking: nil),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        for try await _ in stream {}

        let captured = await backend.capturedParameters()
        #expect(captured.enableThinking == nil)
        #expect(captured.sessionId != nil)
    }

    @Test("dispatchSlot preserves thinkingBudgetTokens through ephemeral session path")
    func dispatchSlotPreservesThinkingBudget() async throws {
        let backend = CapturingBackend()
        let runtime = GenerationSessionManager(generationBackend: backend)

        let stream = try await runtime.streamEventsWithTools(
            modelPath: "/fake",
            modelName: "m",
            messages: [],
            generation: GenerationParameters(
                temperature: nil,
                maxTokens: 10,
                thinkingBudgetTokens: 32
            ),
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        for try await _ in stream {}

        let captured = await backend.capturedParameters()
        #expect(captured.thinkingBudgetTokens == 32)
        #expect(captured.sessionId != nil)
    }
}
