import Foundation
@testable import Inference
import LLMServerModels
import Testing

@Suite(.serialized)
struct MLXSpeculativeDecodingIntegrationTests {
    private var runtimeTestsEnabled: Bool {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS"] == "1"
    }

    private var targetModelPath: String {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_SPECULATIVE_TARGET_MODEL_PATH"]
            ?? "/Volumes/EnvoyUltra/models/mlx-community/Qwen3.6-27B-4bit"
    }

    private var drafterModelPath: String {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_DFLASH_DRAFTER_PATH"]
            ?? "/Volumes/EnvoyUltra/models/z-lab/Qwen3.6-27B-DFlash"
    }

    private var mtpTargetModelPath: String {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_MTP_TARGET_MODEL_PATH"]
            ?? "/Volumes/EnvoyUltra/models/mlx-community/Qwen3.8-27B-4bit"
    }

    private var mtpDrafterModelPath: String {
        ProcessInfo.processInfo.environment["LLMSERVERPLUS_TEST_MTP_DRAFTER_PATH"]
            ?? "/Volumes/EnvoyUltra/models/mlx-community/Qwen3.8-27B-MTP-4bit"
    }

    @Test("DFlash and DDTree generate through MLXGenerationBackend", .timeLimit(.minutes(10)))
    func dflashAndDDTreeGenerate() async throws {
        guard runtimeTestsEnabled else {
            return
        }
        // Official Qwen3.6 DFlash is the current pair; skip when the drafter is not on disk.
        guard FileManager.default.fileExists(atPath: targetModelPath) else {
            return
        }
        guard FileManager.default.fileExists(atPath: drafterModelPath) else {
            return
        }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend()
        let modelName = "speculative-target"

        do {
            for strategy in [
                DraftStrategy.dflash(blockSize: 16),
                .ddtree(branchingBudget: 16, blockSize: 16)
            ] {
                let events = try await generatedEvents(
                    from: backend,
                    modelName: modelName,
                    strategy: strategy
                )

                #expect(await backend._testLastAppliedDraftStrategy() == strategy)
                #expect(!events.isEmpty)
                #expect(events.contains { event in
                    if case let .tokens(text) = event {
                        return !text.isEmpty
                    }
                    return false
                })
            }
        } catch {
            await backend.unloadModel(name: modelName)
            throw error
        }
        await backend.unloadModel(name: modelName)
    }

    @Test("split MTP sidecar generates through MLXGenerationBackend", .timeLimit(.minutes(10)))
    func splitMTPSidecarGenerates() async throws {
        guard runtimeTestsEnabled else {
            return
        }
        guard FileManager.default.fileExists(atPath: mtpTargetModelPath) else {
            return
        }
        guard FileManager.default.fileExists(atPath: mtpDrafterModelPath) else {
            return
        }

        let mlxTestLock = lockSerializedMLXTest()
        defer { mlxTestLock.unlock() }

        let backend = MLXGenerationBackend()
        let modelName = "mtp-target"
        let strategy = DraftStrategy.mtp(blockSize: 4)
        let parameters = GenerationParameters(
            temperature: 0,
            maxTokens: 8,
            topPOverride: nil,
            topKOverride: nil,
            minPOverride: nil,
            repetitionPenalty: nil,
            presencePenalty: nil,
            frequencyPenalty: nil,
            draftModelPath: mtpDrafterModelPath,
            draftStrategy: strategy
        )

        do {
            let stream = backend.generate(
                requestId: "speculative-mtp",
                modelPath: mtpTargetModelPath,
                modelName: modelName,
                messages: [.init(role: "user", content: .text("Reply with OK."))],
                parameters: parameters,
                stopSequences: [],
                tools: [],
                toolChoice: nil
            )
            var events: [ModelRuntimeEvent] = []
            for try await event in stream {
                events.append(event)
            }
            #expect(await backend._testLastAppliedDraftStrategy() == strategy)
            #expect(!events.isEmpty)
            #expect(events.contains { event in
                if case let .tokens(text) = event {
                    return !text.isEmpty
                }
                return false
            })
        } catch {
            await backend.unloadModel(name: modelName)
            throw error
        }
        await backend.unloadModel(name: modelName)
    }

    private func generatedEvents(
        from backend: MLXGenerationBackend,
        modelName: String,
        strategy: DraftStrategy
    ) async throws -> [ModelRuntimeEvent] {
        let parameters = GenerationParameters(
            temperature: 0,
            maxTokens: 8,
            topPOverride: nil,
            topKOverride: nil,
            minPOverride: nil,
            repetitionPenalty: nil,
            presencePenalty: nil,
            frequencyPenalty: nil,
            draftModelPath: drafterModelPath,
            draftStrategy: strategy
        )
        let stream = backend.generate(
            requestId: "speculative-\(strategy.kindName)",
            modelPath: targetModelPath,
            modelName: modelName,
            messages: [.init(role: "user", content: .text("Reply with OK."))],
            parameters: parameters,
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        var events: [ModelRuntimeEvent] = []
        for try await event in stream {
            events.append(event)
        }
        return events
    }
}
