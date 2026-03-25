import Foundation
import MLX
import MLXLLM
@preconcurrency import MLXLMCommon
import LLMServerModels

public actor ModelRuntime {
    private var containers: [String: ModelContainer] = [:]
    private var loadingTasks: [String: Task<ModelContainer, Error>] = [:]

    public init() {}

    // MARK: - Model Loading

    public func loadModel(at path: String, name: String) async throws -> ModelContainer {
        if let existing = containers[name] { return existing }
        if let existingTask = loadingTasks[name] { return try await existingTask.value }

        let task = Task<ModelContainer, Error> {
            let configuration = ModelConfiguration(directory: URL(fileURLWithPath: path))
            return try await loadModelContainer(configuration: configuration)
        }
        loadingTasks[name] = task

        do {
            let container = try await task.value
            containers[name] = container
            loadingTasks[name] = nil
            return container
        } catch {
            loadingTasks[name] = nil
            throw error
        }
    }

    public func unloadModel(name: String) {
        containers.removeValue(forKey: name)
        loadingTasks[name]?.cancel()
        loadingTasks.removeValue(forKey: name)
        Stream.gpu.synchronize()
        Memory.clearCache()
    }

    // MARK: - Complete (non-streaming)

    public func complete(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        maxTokens: Int = 2048,
        temperature: Float = 0.7
    ) async throws -> String {
        let container = try await loadModel(at: modelPath, name: modelName)

        return try await container.perform { (context: ModelContext) in
            let input = UserInput(chat: mapToMLX(messages), processing: .init())
            let lmInput = try await context.processor.prepare(input: input)
            let promptTokens = lmInput.text.tokens.asArray(Int.self)

            let params = GenerateParameters(maxTokens: maxTokens, temperature: temperature)
            let cache = makePromptCache(model: context.model, parameters: params)
            let iterator = try withError {
                try TokenIterator(input: lmInput, model: context.model, cache: cache, parameters: params)
            }

            let (stream, _) = generateTokenTask(
                promptTokenCount: promptTokens.count,
                modelConfiguration: context.configuration,
                tokenizer: context.tokenizer,
                iterator: iterator
            )

            var output = ""
            for await generation in stream {
                if case .token(let id) = generation {
                    output += context.tokenizer.decode(tokens: [id])
                }
            }
            return output
        }
    }

    // MARK: - Stream (streaming)

    public func stream(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        maxTokens: Int = 2048,
        temperature: Float = 0.7
    ) async throws -> AsyncThrowingStream<String, Error> {
        let container = try await loadModel(at: modelPath, name: modelName)

        return AsyncThrowingStream { continuation in
            Task {
                do {
                    try await container.perform { (context: ModelContext) in
                        let input = UserInput(chat: mapToMLX(messages), processing: .init())
                        let lmInput = try await context.processor.prepare(input: input)
                        let promptTokens = lmInput.text.tokens.asArray(Int.self)

                        let params = GenerateParameters(maxTokens: maxTokens, temperature: temperature)
                        let cache = makePromptCache(model: context.model, parameters: params)
                        let iterator = try withError {
                            try TokenIterator(input: lmInput, model: context.model, cache: cache, parameters: params)
                        }

                        let (tokenStream, genTask) = generateTokenTask(
                            promptTokenCount: promptTokens.count,
                            modelConfiguration: context.configuration,
                            tokenizer: context.tokenizer,
                            iterator: iterator
                        )

                        for await generation in tokenStream {
                            if Task.isCancelled { break }
                            if case .token(let id) = generation {
                                let decoded = context.tokenizer.decode(tokens: [id])
                                if !decoded.isEmpty {
                                    continuation.yield(decoded)
                                }
                            }
                        }
                        _ = await genTask.value
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
}

private func mapToMLX(_ messages: [OpenAIModels.ChatMessage]) -> [Chat.Message] {
    messages.compactMap { msg in
        let content: String
        switch msg.content {
        case .text(let t): content = t
        case .parts(let parts): content = parts.compactMap(\.text).joined(separator: "\n")
        case .none: content = ""
        }
        switch msg.role {
        case "system": return .init(role: .system, content: content)
        case "user": return .init(role: .user, content: content)
        case "assistant": return .init(role: .assistant, content: content)
        case "tool": return .init(role: .tool, content: content)
        default: return .init(role: .user, content: content)
        }
    }
}
