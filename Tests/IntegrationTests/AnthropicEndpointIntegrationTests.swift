import Foundation
import Testing
import LLMServerModels
import LLMServerUI
import ServerCore

@Suite("Anthropic Endpoint Integration Tests")
struct AnthropicEndpointIntegrationTests {
    @Test("messages endpoint supports non-streaming anthropic requests")
    func messagesEndpointReturnsAnthropicResponse() async throws {
        let service = AnthropicEndpointModelService()
        let server = LLMServer(config: ServerConfig(port: 0), modelService: service)
        let port = try await server.start()
        defer { Task { try? await server.stop() } }

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "mlx-community/test-model",
            maxTokens: 32,
            messages: [.init(role: "user", content: .text("Hello"))]
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let payload = try JSONCoding.decode(AnthropicModels.MessagesResponse.self, from: data)

        #expect(http.statusCode == 200)
        if case .text(let text)? = payload.content.first {
            #expect(text.text == "anthropic ok")
        } else {
            Issue.record("Expected Anthropic text block")
        }
    }

    @Test("messages endpoint supports streaming anthropic requests")
    func messagesEndpointStreaming() async throws {
        let service = AnthropicEndpointModelService()
        let server = LLMServer(config: ServerConfig(port: 0), modelService: service)
        let port = try await server.start()
        defer { Task { try? await server.stop() } }

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encode(AnthropicModels.MessagesRequest(
            model: "mlx-community/test-model",
            maxTokens: 32,
            messages: [.init(role: "user", content: .text("Hello"))],
            stream: true
        ))

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        let body = String(decoding: data, as: UTF8.self)

        #expect(http.statusCode == 200)
        #expect(body.contains("content_block_delta"))
        #expect(body.contains("anthropic stream ok"))
        #expect(body.contains("message_stop"))
    }
}

private actor AnthropicEndpointModelService: ModelService {
    func listModels() async -> [ModelInfo] { [] }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        OpenAIModels.ChatCompletionResponse(
            id: "anthropic-endpoint-response",
            created: 0,
            model: request.model,
            choices: [.init(index: 0, message: .init(role: "assistant", content: .text("anthropic ok")), finishReason: "stop")]
        )
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.init(id: "anthropic-stream-1", created: 0, model: request.model, choices: [.init(index: 0, delta: .init(role: "assistant"))]))
            continuation.yield(.init(id: "anthropic-stream-1", created: 0, model: request.model, choices: [.init(index: 0, delta: .init(content: "anthropic stream ok"))]))
            continuation.yield(.init(id: "anthropic-stream-1", created: 0, model: request.model, choices: [.init(index: 0, delta: .init(), finishReason: "stop")]))
            continuation.finish()
        }
    }
}
