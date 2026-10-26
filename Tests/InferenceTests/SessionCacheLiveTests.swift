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
            ?? "/Volumes/EnvoyUltra/models/lmstudio-community/Phi-4-mini-reasoning-MLX-4bit"
    }

    private var qwenModelPath: String {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_SESSION_QWEN_MODEL_PATH"]
            ?? "/Volumes/EnvoyUltra/models/mlx-community/Qwen3.8-27B-4bit"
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

    @Test("Qwen3.8 VLM text-only turns still rebuild the prefix")
    func qwenTextOnlySessionStillRebuilds() async {
        guard runtimeTestsEnabled, FileManager.default.fileExists(atPath: qwenModelPath) else {
            return
        }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(maxCachedModels: 1)
        let modelName = "session-cache-qwen-live"
        let sessionId = "session-cache-qwen-live-\(UUID().uuidString)"
        // Known gap: the Qwen VLM container reports a non-nil M-RoPE state and
        // the carrier-aware cache alignment fails, so ChatSession rebuilds.
        // Phase 32 stays open on this row; the test flips to a hard assertion
        // when the container reuses the prefix.
        await withKnownIssue("Qwen3.8 VLM text-only session cache rebuilds") {
            let cached = try await twoTurnCachedTokens(
                backend: backend, modelPath: qwenModelPath, modelName: modelName,
                sessionId: sessionId
            )
            #expect(cached > 0, "turn 2 must attribute a reused KV prefix")
        }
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

    private func twoTurnCachedTokens(
        backend: MLXGenerationBackend,
        modelPath: String,
        modelName: String,
        sessionId: String
    ) async throws -> Int {
        let parameters = GenerationParameters(
            temperature: 0,
            maxTokens: 1,
            sessionId: sessionId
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
