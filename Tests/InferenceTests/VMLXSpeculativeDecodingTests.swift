import Foundation
@testable import Inference
import LLMServerModels
import Testing

@Suite("Speculative decoding — Phase 5")
struct VMLXSpeculativeDecodingTests {
    @Test("DraftStrategy kindName returns correct strategy names")
    func testKindName() {
        #expect(DraftStrategy.autoregressive(numDraftTokens: 4).kindName == "autoregressive")
        #expect(DraftStrategy.dflash(blockSize: 4).kindName == "dflash")
        #expect(DraftStrategy.ddtree(branchingBudget: 16, blockSize: 4).kindName == "ddtree")
        #expect(DraftStrategy.mtp(blockSize: 4).kindName == "mtp")
    }

    @Test("DraftStrategy.usesBlockDiffusion discriminates strategies")
    func testUsesBlockDiffusion() {
        #expect(DraftStrategy.autoregressive(numDraftTokens: 2).usesBlockDiffusion == false)
        #expect(DraftStrategy.dflash(blockSize: 4).usesBlockDiffusion == true)
        #expect(DraftStrategy.ddtree(branchingBudget: 16, blockSize: 4).usesBlockDiffusion == true)
        #expect(DraftStrategy.mtp(blockSize: 4).usesBlockDiffusion == false)
        #expect(DraftStrategy.mtp(blockSize: 4).usesMTP == true)
    }

    @Test("DraftStrategy defaults to nil in GenerationParameters")
    func draftStrategyDefaultsToNil() {
        let params = GenerationParameters(
            temperature: 0.7,
            maxTokens: 2048
        )
        #expect(params.draftStrategy == nil)
    }

    @Test("DraftStrategy is preserved through GenerationParameters init")
    func draftStrategyPreserved() {
        let strategy = DraftStrategy.dflash(blockSize: 8)
        let params = GenerationParameters(
            temperature: 0.7,
            maxTokens: 2048,
            draftStrategy: strategy
        )
        #expect(params.draftStrategy == strategy)
    }

    @Test("DraftStrategy equatable conformance")
    func draftStrategyEquatable() {
        #expect(DraftStrategy.dflash(blockSize: 4) == DraftStrategy.dflash(blockSize: 4))
        #expect(DraftStrategy.dflash(blockSize: 4) != DraftStrategy.dflash(blockSize: 8))
        #expect(DraftStrategy.ddtree(branchingBudget: 16, blockSize: 4) == DraftStrategy.ddtree(
            branchingBudget: 16,
            blockSize: 4
        ))
        #expect(DraftStrategy.ddtree(branchingBudget: 16, blockSize: 4) != DraftStrategy.ddtree(
            branchingBudget: 32,
            blockSize: 4
        ))
        #expect(DraftStrategy.autoregressive(numDraftTokens: 4) != DraftStrategy.dflash(blockSize: 4))
    }

    @Test("Strategy is forwarded through GenerationSessionManager.resolveParameters")
    func strategyForwardedThroughRuntime() async {
        let backend = MockGenerationBackend()
        let runtime = GenerationSessionManager(generationBackend: backend, maxConcurrentSlots: 1, maxQueueDepth: 10)

        let strategy = DraftStrategy.dflash(blockSize: 4)
        let params = GenerationParameters(
            temperature: 0.7,
            maxTokens: 512,
            draftModelPath: "/tmp/drafter",
            draftStrategy: strategy
        )

        _ = try? await runtime.respondWithToolsAndUsage(
            modelPath: "/tmp/model",
            modelName: "test-model",
            messages: [],
            generation: params,
            stopSequences: [],
            tools: [],
            toolChoice: nil
        )

        let captured = backend.lastParameters
        #expect(captured?.draftStrategy == strategy)
    }
}

private final class MockGenerationBackend: GenerationBackend, @unchecked Sendable {
    private(set) var lastParameters: GenerationParameters?

    func generate(
        requestId: String,
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        parameters: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        lastParameters = parameters
        return AsyncThrowingStream { $0.finish() }
    }

    func preloadModel(at path: String, name: String) async throws {}
    func prefixCacheStats() async -> PrefixCacheStats {
        PrefixCacheStats()
    }
}
