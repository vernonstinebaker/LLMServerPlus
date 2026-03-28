import Foundation
import Testing
import Inference
import LLMServerModels

@Suite("MLXService Tests")
struct MLXServiceTests {
    @Test("completeChat converts tool invocation into OpenAI tool call response")
    func completeChatToolInvocation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(
            response: .failure(ServiceToolInvocation(toolName: "lookup_weather", jsonArguments: #"{"city":"SF"}"#))
        )
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let response = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            tools: [.init(function: .init(name: "lookup_weather", parameters: .object([:]))) ]
        ))

        #expect(response.choices.first?.finishReason == "tool_calls")
        #expect(response.choices.first?.message.toolCalls?.first?.function.name == "lookup_weather")
    }

    @Test("streamChat converts streaming tool hints into chunk tool call")
    func streamChatToolInvocation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime(
            streamFactory: {
                AsyncThrowingStream { continuation in
                    continuation.yield(StreamingToolHint.encode("lookup_weather"))
                    continuation.yield(StreamingToolHint.encodeArgs(#"{"city":"SF"}"#))
                    continuation.finish(throwing: ServiceToolInvocation(toolName: "lookup_weather", jsonArguments: #"{"city":"SF"}"#))
                }
            }
        )
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        let stream = try await service.streamChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            tools: [.init(function: .init(name: "lookup_weather", parameters: .object([:]))) ]
        ))

        var chunks: [OpenAIModels.ChatCompletionChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }

        let toolChunk = try #require(chunks.last)
        #expect(toolChunk.choices.first?.finishReason == "tool_calls")
        #expect(toolChunk.choices.first?.delta.toolCalls?.first?.function.name == "lookup_weather")
    }

    @Test("session id is propagated into runtime generation parameters")
    func sessionIdPropagation() async throws {
        let root = try makeModelRoot()
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: root)) }

        let runtime = StubRuntime()
        let service = MLXService(modelsDirectory: root, runtime: runtime)

        _ = try await service.completeChat(request: .init(
            model: "org/model",
            messages: [.init(role: "user", content: .text("hi"))],
            sessionId: "bench-session"
        ))

        let generation = await runtime.lastGeneration
        #expect(generation?.sessionId == "bench-session")
    }

    private func makeModelRoot() throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let modelDir = root.appendingPathComponent("org/model", isDirectory: true)
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        try "{}".write(to: modelDir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        return root.path
    }
}

private actor StubRuntime: ModelRuntimeServing {
    enum Response {
        case success(String)
        case failure(ServiceToolInvocation)
    }

    private let response: Response
    private let streamFactory: () -> AsyncThrowingStream<String, Error>
    private(set) var lastGeneration: GenerationParameters?

    init(
        response: Response = .success("ok"),
        streamFactory: @escaping () -> AsyncThrowingStream<String, Error> = {
            AsyncThrowingStream { continuation in
                continuation.yield("ok")
                continuation.finish()
            }
        }
    ) {
        self.response = response
        self.streamFactory = streamFactory
    }

    func respondWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> String {
        lastGeneration = generation
        switch response {
        case .success(let text):
            return text
        case .failure(let invocation):
            throw invocation
        }
    }

    func streamWithTools(
        modelPath: String,
        modelName: String,
        messages: [OpenAIModels.ChatMessage],
        generation: GenerationParameters,
        stopSequences: [String],
        tools: [OpenAIModels.ToolDefinition],
        toolChoice: ToolChoiceOption?
    ) async throws -> AsyncThrowingStream<String, Error> {
        lastGeneration = generation
        return streamFactory()
    }
}
