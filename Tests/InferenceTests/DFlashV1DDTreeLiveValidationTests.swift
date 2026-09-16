import Foundation
@testable import Inference
import LLMServerModels
import Testing

/// Live validation for the newly-activated DFlash v1 / DDTree server paths
/// (Phase 29 loose end): both strategies must engage at the drafter's
/// trained width and track plain greedy decode. On 4-bit quants expect
/// near-tie divergence past a shared prefix — byte equality is a bf16-only
/// guarantee (docs/dflash2-design-notes.md).
@Suite("DFlash v1 / DDTree live validation")
struct DFlashV1DDTreeLiveValidationTests {
    private func runGeneration(
        _ backend: MLXGenerationBackend, modelPath: String, modelName: String,
        messages: [OpenAIModels.ChatMessage], parameters: GenerationParameters
    ) async throws -> String {
        let stream = try await backend.generate(
            requestId: "v1-validation",
            modelPath: modelPath,
            modelName: modelName,
            messages: messages,
            parameters: parameters,
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )
        var text = ""
        for try await event in stream {
            if case let .tokens(chunk) = event {
                text += chunk
            }
        }
        return text
    }

    @Test(
        "DFlash v1 and DDTree track plain greedy decode at trained width",
        .timeLimit(.minutes(10))
    )
    func dflashV1AndDDTreeTrackPlainDecode() async throws {
        guard
            ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1",
            let modelPath = ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_V1_TARGET"],
            let drafterPath = ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_V1_DRAFTER"] else { return }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let prompt = "Write a one-paragraph explanation of how a KV cache speeds up transformer decoding."
        let messages = [OpenAIModels.ChatMessage(role: "user", content: .text(prompt))]

        func decode(_ parameters: GenerationParameters) async throws -> String {
            let backend = MLXGenerationBackend(maxConcurrentInferenceSlots: 1)
            let modelName = "v1-validation-target"
            try await backend.preloadModel(at: modelPath, name: modelName)
            defer { Task { await backend.unloadModel(name: modelName) } }
            return try await runGeneration(
                backend,
                modelPath: modelPath,
                modelName: modelName,
                messages: messages,
                parameters: parameters
            )
        }

        let plain = try await decode(
            GenerationParameters(temperature: 0, maxTokens: 96)
        )
        #expect(!plain.isEmpty)

        for (name, strategy) in [
            ("dflash", DraftStrategy.dflash(blockSize: 16)),
            ("ddtree", DraftStrategy.ddtree(branchingBudget: 16, blockSize: 16))
        ] {
            let speculated = try await decode(
                GenerationParameters(
                    temperature: 0, maxTokens: 96,
                    draftModelPath: drafterPath,
                    draftStrategy: strategy
                )
            )
            #expect(!speculated.isEmpty, "\(name) produced no output")
            let common = zip(plain, speculated).prefix(while: { $0 == $1 }).count
            // 64-char floor catches gross corruption; quantized near-tie
            // flips past the shared head are expected and documented.
            #expect(
                common >= 64,
                "\(name) diverged from plain decode too early: common prefix \(common) chars"
            )
        }
    }
}
