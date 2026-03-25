import Foundation
import LLMServerModels

public final class MLXService: ModelService, @unchecked Sendable {
    private let discovery: ModelDiscovery
    private let runtime: ModelRuntime
    private let modelsDirectory: String

    public init(
        modelsDirectory: String,
        discovery: ModelDiscovery = ModelDiscovery(),
        runtime: ModelRuntime = ModelRuntime()
    ) {
        self.discovery = discovery
        self.runtime = runtime
        self.modelsDirectory = modelsDirectory
    }

    public func listModels() async -> [ModelInfo] {
        discovery.scanModels(at: modelsDirectory)
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        guard let modelPath = resolveModelPath(request.model) else {
            throw MLXServiceError.modelNotFound(request.model)
        }

        let text = try await runtime.complete(
            modelPath: modelPath,
            modelName: request.model,
            messages: request.messages,
            maxTokens: request.maxTokens ?? 2048,
            temperature: Float(request.temperature ?? 0.7)
        )

        return OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-\(UUID().uuidString.prefix(8))",
            created: Int64(Date().timeIntervalSince1970),
            model: request.model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: OpenAIModels.ChatMessage(role: "assistant", content: .text(text)),
                finishReason: "stop"
            )],
            usage: OpenAIModels.Usage(promptTokens: 0, completionTokens: 0, totalTokens: 0)
        )
    }

    public func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        guard let modelPath = resolveModelPath(request.model) else {
            throw MLXServiceError.modelNotFound(request.model)
        }

        let tokenStream = try await runtime.stream(
            modelPath: modelPath,
            modelName: request.model,
            messages: request.messages,
            maxTokens: request.maxTokens ?? 2048,
            temperature: Float(request.temperature ?? 0.7)
        )

        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)

        return AsyncThrowingStream { continuation in
            Task {
                continuation.yield(OpenAIModels.ChatCompletionChunk(
                    id: id,
                    created: created,
                    model: request.model,
                    choices: [OpenAIModels.ChunkChoice(
                        index: 0,
                        delta: OpenAIModels.Delta(role: "assistant"),
                        finishReason: nil
                    )]
                ))

                do {
                    for try await token in tokenStream {
                        continuation.yield(OpenAIModels.ChatCompletionChunk(
                            id: id,
                            created: created,
                            model: request.model,
                            choices: [OpenAIModels.ChunkChoice(
                                index: 0,
                                delta: OpenAIModels.Delta(content: token),
                                finishReason: nil
                            )]
                        ))
                    }

                    continuation.yield(OpenAIModels.ChatCompletionChunk(
                        id: id,
                        created: created,
                        model: request.model,
                        choices: [OpenAIModels.ChunkChoice(
                            index: 0,
                            delta: OpenAIModels.Delta(),
                            finishReason: "stop"
                        )]
                    ))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private func resolveModelPath(_ modelID: String) -> String? {
        let parts = modelID.split(separator: "/").map(String.init)
        let url = parts.reduce(URL(fileURLWithPath: modelsDirectory)) { partial, component in
            partial.appendingPathComponent(component)
        }

        guard FileManager.default.fileExists(atPath: url.appendingPathComponent("config.json").path) else {
            return nil
        }

        return url.path
    }
}

public enum MLXServiceError: Error, Sendable, CustomStringConvertible {
    case modelNotFound(String)

    public var description: String {
        switch self {
        case .modelNotFound(let name):
            "Model not found: \(name)"
        }
    }
}
