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
            enableThinking: false
        )
        let firstStream = backend.generate(
            requestId: "cancelled-session-turn-1",
            modelPath: qwenModelPath,
            modelName: modelName,
            messages: firstMessages,
            parameters: parameters,
            stopSequences: [],
            tools: [],
            toolChoice: nil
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
            modelPath: qwenModelPath,
            modelName: modelName,
            messages: secondMessages,
            parameters: parameters,
            stopSequences: [],
            tools: [],
            toolChoice: nil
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

    @Test("a tool-bearing session without a stable key does not reuse", .timeLimit(.minutes(10)))
    func toolBearingSessionWithoutKeyDoesNotReuse() async throws {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: qwenModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(maxCachedModels: 1)
        let modelName = "session-cache-tools-nokey"
        let (firstTurn1Cached, _) = try await toolBearingTwoTurnCachedTokens(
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
        #expect(secondTurn1Cached == 0, "sessions must not share a carried prefix")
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
        _ = try await toolBearingTwoTurnCachedTokens(
            backend: backend,
            modelPath: qwenModelPath,
            modelName: modelName,
            sessionId: sessionId,
            mutateToolCallArguments: false
        )
        let (_, turn2Cached) = try await toolBearingTwoTurnCachedTokens(
            backend: backend,
            modelPath: qwenModelPath,
            modelName: modelName,
            sessionId: sessionId,
            mutateToolCallArguments: true
        )
        #expect(turn2Cached == 0, "rewritten tool-call arguments must rebuild, not reuse")
        let outcome = await backend._testLastSessionOutcome()
        #expect(outcome == "diverged")
        await backend.unloadModel(name: modelName)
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
            enableThinking: false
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
            modelPath: modelPath,
            modelName: modelName,
            messages: firstMessages,
            parameters: parameters,
            stopSequences: [],
            tools: tools,
            toolChoice: nil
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
            modelPath: modelPath,
            modelName: modelName,
            messages: secondMessages,
            parameters: parameters,
            stopSequences: [],
            tools: tools,
            toolChoice: nil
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
            enableThinking: false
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
                modelPath: modelPath,
                modelName: modelName,
                messages: firstMessages,
                parameters: parameters,
                stopSequences: [],
                tools: [],
                toolChoice: nil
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
                modelPath: modelPath,
                modelName: modelName,
                messages: secondMessages,
                parameters: parameters,
                stopSequences: [],
                tools: [],
                toolChoice: nil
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
