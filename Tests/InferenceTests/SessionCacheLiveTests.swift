import Foundation
@testable import Inference
import LLMServerModels
import MLXLMCommon
import Testing

@Suite(.serialized)
struct SessionCacheLiveTests {
    private var runtimeTestsEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"
    }

    private var phiModelPath: String {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_SESSION_MODEL_PATH"]
            ?? "/path/to/models/lmstudio-community/Phi-4-mini-reasoning-MLX-4bit"
    }

    private var qwenModelPath: String {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_SESSION_QWEN_MODEL_PATH"]
            ?? "/path/to/models/mlx-community/Qwen3.8-27B-4bit"
    }

    private var qwen4ModelPath: String {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_QWEN4_MODEL_PATH"]
            ?? "/Volumes/EnvoyUltra/models/mlx-community/Qwen4-35B-A3B-4bit"
    }

    @Test("a repeated session id reuses the previous turn's KV prefix", .timeLimit(.minutes(10)))
    func sameSessionReusesPrefix() async throws {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: phiModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(maxCachedModels: 1)
        let modelName = "session-cache-live"
        let sessionId = "session-cache-live-\(UUID().uuidString)"
        let cached = try await twoTurnCachedTokens(
            backend: backend, modelPath: phiModelPath, modelName: modelName,
            sessionId: sessionId
        )
        #expect(cached > 0, "turn 2 must attribute a reused KV prefix")
        await backend.unloadModel(name: modelName)
    }

    @Test("Qwen3.8 VLM text-only turns reuse the KV prefix", .timeLimit(.minutes(10)))
    func qwenTextOnlySessionReusesPrefix() async throws {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: qwenModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(maxCachedModels: 1)
        let modelName = "session-cache-qwen-live"
        let sessionId = "session-cache-qwen-live-\(UUID().uuidString)"
        let cached = try await twoTurnCachedTokens(
            backend: backend, modelPath: qwenModelPath, modelName: modelName,
            sessionId: sessionId
        )
        #expect(cached > 0, "turn 2 must attribute a reused KV prefix")
        await backend.unloadModel(name: modelName)
    }

    @Test("text-only Qwen VLM prepare drops the attention mask", .timeLimit(.minutes(10)))
    func textOnlyQwenPrepareDropsMask() async throws {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: qwenModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }
        let container = try await MLXGenerationBackend.loadContainerForURL(
            URL(fileURLWithPath: qwenModelPath), isVLM: true
        )
        let input = try await container.prepare(
            input: MLXLMCommon.UserInput(chat: [.user("Hello")], processing: .init())
        )
        #expect(input.text.mask == nil)
        #expect(input.image == nil)
        #expect(input.video == nil)
    }

    @Test("a cancelled carried turn rebuilds the next turn safely", .timeLimit(.minutes(10)))
    func cancelledPrefillKeepsCarriedSessionUsable() async throws {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: qwenModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(maxCachedModels: 1)
        let modelName = "session-cache-cancelled-prefill"
        let sessionId = "session-cache-cancelled-prefill-\(UUID().uuidString)"
        _ = try await twoTurnCachedTokens(
            backend: backend, modelPath: qwenModelPath, modelName: modelName,
            sessionId: sessionId
        )
        let established = await backend._testLastSessionReuse()
        #expect(established, "the cancellation test must start with a carried session")
        let prompt = Array(repeating: "The quick brown fox jumps over the lazy dog. ", count: 512)
            .joined()
        let firstMessages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("Answer concisely.")),
            .init(role: "user", content: .text(prompt + "Reply OK."))
        ]
        let parameters = GenerationParameters(
            temperature: 0,
            maxTokens: 32,
            sessionId: sessionId,
            clientSessionId: sessionId,
            thinking: .disabled
        )
        let firstStream = backend.generate(
            requestId: "cancelled-session-turn-1",
            request: GenerationRequest(
                modelPath: qwenModelPath,
                modelName: modelName,
                messages: firstMessages,
                generation: parameters
            )
        )
        let firstTask = Task {
            var answer = ""
            for try await event in firstStream {
                if case let .tokens(text) = event {
                    answer += text
                }
            }
            return answer
        }
        do {
            try await Task.sleep(for: .milliseconds(100))
        } catch {
            firstTask.cancel()
            _ = await firstTask.result
            throw error
        }
        firstTask.cancel()
        let result = await firstTask.result
        let firstAnswer: String
        switch result {
        case let .success(answer):
            firstAnswer = answer
        case let .failure(error) where error is CancellationError:
            firstAnswer = ""
        case let .failure(error):
            throw error
        }

        let secondMessages = firstMessages + [
            .init(role: "assistant", content: .text(firstAnswer)),
            .init(role: "user", content: .text("Reply OK again."))
        ]
        let second = try await collect(backend.generate(
            requestId: "cancelled-session-turn-2",
            request: GenerationRequest(
                modelPath: qwenModelPath,
                modelName: modelName,
                messages: secondMessages,
                generation: parameters
            )
        ))
        let answer = second.compactMap { event -> String? in
            if case let .tokens(text) = event { return text }
            return nil
        }.joined()
        #expect(!answer.isEmpty)
        let cached = second.compactMap { event -> Int? in
            if case let .usage(_, _, cachedTokens, _) = event { return cachedTokens }
            return nil
        }.last ?? 0
        #expect(cached == 0, "a cancelled turn is discarded and must not reuse its partial transcript")
        await backend.unloadModel(name: modelName)
    }

    @Test("a tool-bearing session reuses the KV prefix", .timeLimit(.minutes(10)))
    func toolBearingSessionReusesPrefix() async throws {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: qwenModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(maxCachedModels: 1)
        let modelName = "session-cache-tools-live"
        let sessionId = "session-cache-tools-live-\(UUID().uuidString)"
        let (turn1Cached, turn2Cached) = try await toolBearingTwoTurnCachedTokens(
            backend: backend,
            modelPath: qwenModelPath,
            modelName: modelName,
            sessionId: sessionId,
            mutateToolCallArguments: false
        )
        #expect(turn1Cached == 0, "turn 1 of a fresh session must not attribute cache")
        #expect(turn2Cached > 0, "turn 2 of a tool-bearing session must attribute a reused KV prefix")
        await backend.unloadModel(name: modelName)
    }

    @Test("a tool-bearing session without a stable key does not leak conversation history", .timeLimit(.minutes(10)))
    func toolBearingSessionWithoutKeyDoesNotReuse() async throws {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: qwenModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(maxCachedModels: 1)
        let modelName = "session-cache-tools-nokey"
        let (firstTurn1Cached, firstTurn2Cached) = try await toolBearingTwoTurnCachedTokens(
            backend: backend,
            modelPath: qwenModelPath,
            modelName: modelName,
            sessionId: "nokey-\(UUID().uuidString)",
            mutateToolCallArguments: false
        )
        let (secondTurn1Cached, _) = try await toolBearingTwoTurnCachedTokens(
            backend: backend,
            modelPath: qwenModelPath,
            modelName: modelName,
            sessionId: "nokey-\(UUID().uuidString)",
            mutateToolCallArguments: false
        )
        #expect(firstTurn1Cached == 0, "an unrelated session's first turn must not attribute cache")
        #expect(
            secondTurn1Cached < firstTurn2Cached,
            "an unrelated session may share the preamble but must not reuse the prior conversation prefix"
        )
        await backend.unloadModel(name: modelName)
    }

    @Test("a rewritten tool result rebuilds the carried session", .timeLimit(.minutes(10)))
    func divergedToolTranscriptRebuilds() async throws {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: qwenModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(maxCachedModels: 1)
        let modelName = "session-cache-tools-diverged"
        let sessionId = "session-cache-tools-diverged-\(UUID().uuidString)"
        let (_, reusedTurn2Cached) = try await toolBearingTwoTurnCachedTokens(
            backend: backend,
            modelPath: qwenModelPath,
            modelName: modelName,
            sessionId: sessionId,
            mutateToolCallArguments: false
        )
        let (_, divergedTurn2Cached) = try await toolBearingTwoTurnCachedTokens(
            backend: backend,
            modelPath: qwenModelPath,
            modelName: modelName,
            sessionId: sessionId,
            mutateToolCallArguments: true
        )
        #expect(
            divergedTurn2Cached < reusedTurn2Cached,
            "rewritten tool-call arguments must rebuild after the preamble instead of reusing stale turn KV"
        )
        let outcome = await backend._testLastSessionOutcome()
        #expect(outcome == "diverged")
        await backend.unloadModel(name: modelName)
    }

    @Test("Qwen4 reuses a 20-tool preamble across independent stateless requests", .timeLimit(.minutes(10)))
    func qwen4TwentyToolPreambleReusesAcrossStatelessRequests() async throws {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: qwen4ModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(
            maxCachedModels: 1,
            prefixCachePolicy: PrefixCachePolicy(maxPrefixCachesPerModel: 2)
        )
        let modelName = "mlx-community/Qwen4-35B-A3B-4bit"
        let tools = Self.twentySampleTools()
        let systemPrompt = Self.agentSystemPrompt
        let params = GenerationParameters(temperature: 0, maxTokens: 16, thinking: .disabled)

        let first = try await collect(backend.generate(
            requestId: "qwen4-preamble-1",
            request: GenerationRequest(
                modelPath: qwen4ModelPath,
                modelName: modelName,
                messages: [
                    .init(role: "system", content: .text(systemPrompt)),
                    .init(role: "user", content: .text("Reply with the single word ALPHA."))
                ],
                generation: params,
                tools: tools
            )
        ))
        let second = try await collect(backend.generate(
            requestId: "qwen4-preamble-2",
            request: GenerationRequest(
                modelPath: qwen4ModelPath,
                modelName: modelName,
                messages: [
                    .init(role: "system", content: .text(systemPrompt)),
                    .init(role: "user", content: .text("Completely unrelated request: reply with the word BETA."))
                ],
                generation: params,
                tools: tools
            )
        ))

        let firstCached = Self.cachedTokens(in: first)
        let secondCached = Self.cachedTokens(in: second)
        #expect(firstCached == 0, "cold first turn must not report cached tokens")
        #expect(secondCached > 0, "stateless second turn sharing the 20-tool preamble must reuse cached tokens")
        #expect(await backend._testPreambleCacheCount() == 1)
        await backend.unloadModel(name: modelName)
    }

    @Test(
        "Qwen4 thinking budget forces </think> cleanly and emits tool call with preamble reuse",
        .timeLimit(.minutes(10))
    )
    func qwen4ThinkingBudgetForcesCloseAndReusesPreamble() async throws {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: qwen4ModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(
            maxCachedModels: 1,
            prefixCachePolicy: PrefixCachePolicy(maxPrefixCachesPerModel: 2)
        )
        let modelName = "mlx-community/Qwen4-35B-A3B-4bit"
        let tools = Self.twentySampleTools()
        let systemPrompt = Self.agentSystemPrompt
        let params = GenerationParameters(
            temperature: 0,
            maxTokens: 1024,
            thinkingBudgetTokens: 64
        )
        let prompt = """
        Carefully analyze every single constraint, compare all 20 available tools and their pros and cons \
        in detail, consider edge cases, and then call tool_01 with query "status".
        """
        let first = try await collect(backend.generate(
            requestId: "qwen4-budget-1",
            request: GenerationRequest(
                modelPath: qwen4ModelPath,
                modelName: modelName,
                messages: [
                    .init(role: "system", content: .text(systemPrompt)),
                    .init(role: "user", content: .text(prompt))
                ],
                generation: params,
                tools: tools
            )
        ))
        let second = try await collect(backend.generate(
            requestId: "qwen4-budget-2",
            request: GenerationRequest(
                modelPath: qwen4ModelPath,
                modelName: modelName,
                messages: [
                    .init(role: "system", content: .text(systemPrompt)),
                    .init(role: "user", content: .text("Call tool_01 with query \"ping\"."))
                ],
                generation: params,
                tools: tools
            )
        ))

        let hasToolOrText = first.contains { event in
            switch event {
            case .toolInvocation: true
            case let .tokens(text): !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            default: false
            }
        }
        let firstCompletion = first.compactMap { event -> Int? in
            if case let .usage(_, completion, _, _) = event { return completion }
            return nil
        }.last ?? 0
        let firstStats = first.compactMap { event -> GenerationRuntimeStats? in
            if case let .generationStats(stats) = event { return stats }
            return nil
        }.last
        let firstReasoning = firstStats?.reasoningTokens ?? -1
        let secondCached = Self.cachedTokens(in: second)

        #expect(hasToolOrText, "forced </think> must emit a tool call or non-empty text, not empty EOS")
        #expect(
            firstReasoning >= 0 && firstReasoning <= 80,
            "expected reasoning tokens <= 80 (budget 64), got \(firstReasoning) (total=\(firstCompletion))"
        )
        #expect(firstCompletion > 0 && firstCompletion < 1024, "expected completion < 1024, got \(firstCompletion)")
        #expect(secondCached > 0, "expected preamble cache reuse on turn 2, got \(secondCached)")
        await backend.unloadModel(name: modelName)
    }

    @Test(
        "Qwen4 serializes two concurrent tool-bearing bot sessions safely when slots > 1",
        .timeLimit(.minutes(10))
    )
    func qwen4TwoConcurrentBotsSerializeSafely() async throws {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: qwen4ModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(
            maxCachedModels: 1,
            maxConcurrentInferenceSlots: 2,
            prefixCachePolicy: PrefixCachePolicy(maxPrefixCachesPerModel: 2),
            maxCarriedSessions: 4
        )
        let modelName = "mlx-community/Qwen4-35B-A3B-4bit"
        let tools = Self.twentySampleTools()
        let systemPrompt = Self.agentSystemPrompt

        func makeRequest(user: String, prompt: String) -> GenerationRequest {
            GenerationRequest(
                modelPath: qwen4ModelPath,
                modelName: modelName,
                messages: [
                    .init(role: "system", content: .text(systemPrompt)),
                    .init(role: "user", content: .text(prompt))
                ],
                generation: GenerationParameters(
                    temperature: 0,
                    maxTokens: 32,
                    user: user,
                    thinking: .disabled
                ),
                tools: tools
            )
        }

        async let first = collect(backend.generate(
            requestId: "qwen4-concurrent-bot-a",
            request: makeRequest(user: "bot-a", prompt: "Reply with the single word ALPHA.")
        ))
        async let second = collect(backend.generate(
            requestId: "qwen4-concurrent-bot-b",
            request: makeRequest(user: "bot-b", prompt: "Reply with the single word BETA.")
        ))

        let results = try await [first, second]
        for events in results {
            let sawUsage = events.contains { event in
                if case .usage = event { return true }
                return false
            }
            #expect(sawUsage, "each concurrent bot request must complete with usage")
        }
        await backend.unloadModel(name: modelName)
    }

    @Test("Qwen4 keeps multi-turn role==tool continuations on SessionCache", .timeLimit(.minutes(10)))
    func qwen4MultiTurnToolResultReusesSession() async throws {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: qwen4ModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(
            maxCachedModels: 1,
            prefixCachePolicy: PrefixCachePolicy(maxPrefixCachesPerModel: 2)
        )
        let modelName = "mlx-community/Qwen4-35B-A3B-4bit"
        let sessionId = "qwen4-tool-turn-\(UUID().uuidString)"
        let tools = Self.twentySampleTools()
        let params = GenerationParameters(
            temperature: 0,
            maxTokens: 64,
            sessionId: sessionId,
            clientSessionId: sessionId,
            thinking: .disabled
        )
        let firstMessages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text(Self.agentSystemPrompt)),
            .init(role: "user", content: .text("Call tool_01 with query \"status\" right now."))
        ]
        let first = try await collect(backend.generate(
            requestId: "qwen4-tool-turn-1",
            request: GenerationRequest(
                modelPath: qwen4ModelPath,
                modelName: modelName,
                messages: firstMessages,
                generation: params,
                tools: tools
            )
        ))
        let invocation = try #require(
            first.compactMap { event -> (name: String, argsJSON: String)? in
                if case let .toolInvocation(name, argsJSON) = event { return (name, argsJSON) }
                return nil
            }.first,
            "Qwen4 turn 1 must emit a tool invocation"
        )
        let secondMessages = firstMessages + [
            .init(
                role: "assistant",
                content: .text(""),
                toolCalls: [.init(id: "call-qwen4-1", type: "function", function: .init(
                    name: invocation.name,
                    arguments: invocation.argsJSON
                ))]
            ),
            .init(
                role: "tool",
                content: .text(#"{"status":"ok","value":"ready-99"}"#),
                name: invocation.name,
                toolCallId: "call-qwen4-1"
            )
        ]
        let second = try await collect(backend.generate(
            requestId: "qwen4-tool-turn-2",
            request: GenerationRequest(
                modelPath: qwen4ModelPath,
                modelName: modelName,
                messages: secondMessages,
                generation: params,
                tools: tools
            )
        ))

        #expect(await backend._testLastSessionReuse(), "role==tool turn must reuse the active SessionCache")
        #expect(Self.cachedTokens(in: second) > 0, "role==tool continuation must report reused cached tokens")
        await backend.unloadModel(name: modelName)
    }

    private static let agentSystemPrompt =
        "You are an autonomous systems engineering assistant. Always follow tool schemas precisely "
            + "and prefer calling the most specific available tool when asked to retrieve or inspect data."

    private static func twentySampleTools() -> [OpenAIModels.ToolDefinition] {
        (1 ... 20).map { index in
            let name = String(format: "tool_%02d", index)
            return OpenAIModels.ToolDefinition(function: .init(
                name: name,
                description: "Inspect subsystem \(index) and return structured diagnostics, metrics, and status.",
                parameters: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "query": .object([
                            "type": .string("string"),
                            "description": .string("Selector or key for subsystem \(index).")
                        ]),
                        "limit": .object([
                            "type": .string("integer"),
                            "description": .string("Maximum number of entries to return from subsystem \(index).")
                        ])
                    ]),
                    "required": .array([.string("query")])
                ])
            ))
        }
    }

    private static func cachedTokens(in events: [ModelRuntimeEvent]) -> Int {
        events.compactMap { event -> Int? in
            if case let .usage(_, _, cachedTokens, _) = event { return cachedTokens }
            return nil
        }.last ?? 0
    }

    private func toolBearingTwoTurnCachedTokens(
        backend: MLXGenerationBackend,
        modelPath: String,
        modelName: String,
        sessionId: String,
        mutateToolCallArguments: Bool
    ) async throws -> (turn1Cached: Int, turn2Cached: Int) {
        let tools = [OpenAIModels.ToolDefinition(function: .init(
            name: "read_dms",
            description: "Read a value from the DMS store by key.",
            parameters: nil
        ))]
        let parameters = GenerationParameters(
            temperature: 0,
            maxTokens: 32,
            sessionId: sessionId,
            clientSessionId: sessionId,
            thinking: .disabled
        )
        let firstMessages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("You must call tools when asked to.")),
            .init(
                role: "user",
                content: .text("Use the read_dms tool with key \"alpha\" now. Do not answer in words.")
            )
        ]

        let first = try await collect(backend.generate(
            requestId: "tool-session-turn-1",
            request: GenerationRequest(
                modelPath: modelPath,
                modelName: modelName,
                messages: firstMessages,
                generation: parameters,
                tools: tools
            )
        ))
        let invocation = first.compactMap { event -> (name: String, argsJSON: String)? in
            if case let .toolInvocation(name, argsJSON) = event {
                return (name, argsJSON)
            }
            return nil
        }.first
        let toolCall = try #require(
            invocation,
            "turn 1 must emit a tool call for the tool-bearing session test"
        )

        let toolResult = "{\"status\": \"ok\", \"value\": \"bern-42\"}"
        let echoedArguments = mutateToolCallArguments ? "{\"key\": \"beta\"}" : toolCall.argsJSON
        let secondMessages = firstMessages + [
            .init(
                role: "assistant",
                content: .text(""),
                toolCalls: [
                    .init(
                        id: "call-live-1",
                        type: "function",
                        function: .init(name: toolCall.name, arguments: echoedArguments)
                    )
                ]
            ),
            .init(
                role: "tool",
                content: .text(toolResult),
                name: toolCall.name,
                toolCallId: "call-live-1"
            ),
            .init(role: "user", content: .text("The tool returned a value. Now reply with the single word DONE."))
        ]

        let second = try await collect(backend.generate(
            requestId: "tool-session-turn-2",
            request: GenerationRequest(
                modelPath: modelPath,
                modelName: modelName,
                messages: secondMessages,
                generation: parameters,
                tools: tools
            )
        ))
        func cachedTokens(in events: [ModelRuntimeEvent]) -> Int {
            events.compactMap { event -> Int? in
                if case let .usage(_, _, cachedTokens, _) = event {
                    return cachedTokens
                }
                return nil
            }.last ?? 0
        }
        return (cachedTokens(in: first), cachedTokens(in: second))
    }

    private func twoTurnCachedTokens(
        backend: MLXGenerationBackend,
        modelPath: String,
        modelName: String,
        sessionId: String
    ) async throws -> Int {
        let parameters = GenerationParameters(
            temperature: 0,
            maxTokens: 1,
            sessionId: sessionId,
            clientSessionId: sessionId,
            thinking: .disabled
        )
        let prompt = Array(repeating: "The quick brown fox jumps over the lazy dog. ", count: 48)
            .joined()
        let firstMessages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("Answer with one word.")),
            .init(role: "user", content: .text(prompt + "Reply OK."))
        ]

        let first = try await collect(
            backend.generate(
                requestId: "session-turn-1",
                request: GenerationRequest(
                    modelPath: modelPath,
                    modelName: modelName,
                    messages: firstMessages,
                    generation: parameters
                )
            )
        )
        let answer = first.compactMap { event -> String? in
            if case let .tokens(text) = event {
                return text
            }
            return nil
        }.joined()
        #expect(!answer.isEmpty)

        let secondMessages = firstMessages + [
            .init(role: "assistant", content: .text(answer)),
            .init(role: "user", content: .text("Reply OK again."))
        ]
        let second = try await collect(
            backend.generate(
                requestId: "session-turn-2",
                request: GenerationRequest(
                    modelPath: modelPath,
                    modelName: modelName,
                    messages: secondMessages,
                    generation: parameters
                )
            )
        )
        return second.compactMap { event -> Int? in
            if case let .usage(_, _, cachedTokens, _) = event {
                return cachedTokens
            }
            return nil
        }.last ?? 0
    }

    private func collect(
        _ stream: AsyncThrowingStream<ModelRuntimeEvent, Error>
    ) async throws -> [ModelRuntimeEvent] {
        var events: [ModelRuntimeEvent] = []
        for try await event in stream {
            events.append(event)
        }
        return events
    }
}
