import Foundation
@testable import Inference
import LLMServerModels
import Testing

private actor IdentifiedStubBackend: GenerationBackend {
    let identifier: GenerationBackendIdentifier

    init(identifier: GenerationBackendIdentifier) {
        self.identifier = identifier
    }

    nonisolated func generate(
        requestId _: String,
        modelPath _: String,
        modelName _: String,
        messages _: [OpenAIModels.ChatMessage],
        parameters _: GenerationParameters,
        stopSequences _: [String],
        tools _: [OpenAIModels.ToolDefinition],
        toolChoice _: ToolChoiceOption?
    ) -> AsyncThrowingStream<ModelRuntimeEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

struct GenerationBackendIdentifierTests {
    @Test("GenerationBackendIdentifier encodes stable raw value")
    func codableRoundTrip() throws {
        let data = try JSONEncoder().encode(GenerationBackendIdentifier.mlx)
        #expect(String(data: data, encoding: .utf8) == #""mlx""#)

        let decoded = try JSONDecoder().decode(GenerationBackendIdentifier.self, from: data)
        #expect(decoded == .mlx)
    }

    @Test("MLX backend identifies itself as mlx")
    func mlxBackendIdentifier() {
        let backend = MLXGenerationBackend()
        #expect(backend.identifier == .mlx)
        #expect(backend.identifier != .foundationModels)
        #expect(backend.identifier != .coreAI)
    }

    @Test("GenerationSessionManager exposes injected backend identifier")
    func sessionManagerBackendIdentifier() async {
        let backend = IdentifiedStubBackend(identifier: .mlx)
        let manager = GenerationSessionManager(generationBackend: backend)

        let identifier = await manager.backendIdentifier()

        #expect(identifier == .mlx)
    }
}
