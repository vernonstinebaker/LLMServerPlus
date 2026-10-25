import Foundation
@testable import Inference
import LLMServerModels
import Testing

@Suite(.serialized)
struct FlintLiveTests {
    private var runtimeTestsEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"
    }

    private var modelPath: String {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_FLINT_MODEL_PATH"]
            ?? "/Volumes/EnvoyUltra/models/RecursiveSI/flint-int4"
    }

    private var modelReady: Bool {
        FileManager.default.fileExists(
            atPath: (modelPath as NSString).appendingPathComponent("model-00004.safetensors")
        )
    }

    @Test("loads and generates from the local Flint int4 bundle", .timeLimit(.minutes(15)))
    func flintGenerates() async throws {
        guard runtimeTestsEnabled, modelReady else { return }
        let lock = lockSerializedMLXTest()
        defer { lock.unlock() }

        let backend = MLXGenerationBackend(maxCachedModels: 1)
        let modelName = "flint-int4-live"
        let parameters = GenerationParameters(temperature: 0, maxTokens: 1)
        var text = ""
        var usage: Int?

        do {
            let stream = backend.generate(
                requestId: "flint-live",
                modelPath: modelPath,
                modelName: modelName,
                messages: [.init(role: "user", content: .text("Reply with OK."))],
                parameters: parameters,
                stopSequences: [],
                tools: [],
                toolChoice: nil
            )
            for try await event in stream {
                if case let .tokens(chunk) = event {
                    text += chunk
                }
                if case let .usage(prompt, completion, _, _) = event {
                    usage = prompt + completion
                }
            }
        } catch {
            await backend.unloadModel(name: modelName)
            throw error
        }
        await backend.unloadModel(name: modelName)

        #expect(!text.isEmpty)
        #expect((usage ?? 0) > 0)
    }
}
