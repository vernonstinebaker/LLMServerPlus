import Foundation
import Testing
import LLMServerModels
import NIOCore
import NIOHTTP1
@testable import ServerCore

@Suite("AnthropicHandler Tests")
struct AnthropicHandlerTests {

    // MARK: - handleMessages (non-streaming)

    @Test("handleMessages maps system string to OpenAI system message")
    func handleMessagesSystemString() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))],
            system: .text("You are helpful.")
        )
        let body = try JSONCoding.encode(request)
        let (status, _) = await handler.handleMessages(body: body)
        #expect(status.code == 200)

        let received = await service.lastRequest
        #expect(received?.messages.first?.role == "system")
        if case .text(let t) = received?.messages.first?.content {
            #expect(t == "You are helpful.")
        } else {
            Issue.record("Expected .text system content")
        }
    }

    @Test("handleMessages maps system block array to OpenAI system message")
    func handleMessagesSystemBlocks() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))],
            system: .blocks([.init(type: "text", text: "Be concise.")])
        )
        let body = try JSONCoding.encode(request)
        let (status, _) = await handler.handleMessages(body: body)
        #expect(status.code == 200)

        let received = await service.lastRequest
        if case .text(let t) = received?.messages.first?.content {
            #expect(t == "Be concise.")
        } else {
            Issue.record("Expected .text system content from blocks")
        }
    }

    @Test("handleMessages maps stop-reason 'length' to 'max_tokens'")
    func handleMessagesStopReasonMapping() async throws {
        let service = MockHandlerModelService(finishReason: "length")
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let body = try JSONCoding.encode(request)
        let (_, json) = await handler.handleMessages(body: body)

        let responseData = Data(json.utf8)
        let response = try JSONCoding.decode(AnthropicModels.MessagesResponse.self, from: responseData)
        #expect(response.stopReason == "max_tokens")
    }

    @Test("handleMessages with missing body returns 400")
    func handleMessagesMissingBody() async {
        let handler = AnthropicHandler(modelService: MockHandlerModelService())
        let (status, json) = await handler.handleMessages(body: nil)
        #expect(status.code == 400)
        #expect(json.contains("Missing request body"))
    }

    @Test("handleMessages with invalid body returns 400")
    func handleMessagesInvalidBody() async {
        let handler = AnthropicHandler(modelService: MockHandlerModelService())
        let (status, _) = await handler.handleMessages(body: Data("{}".utf8))
        #expect(status.code == 400)
    }

    @Test("handleMessages propagates model errors as 500")
    func handleMessagesServiceError() async throws {
        let service = MockHandlerModelService(shouldThrow: true)
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 100,
            messages: [.init(role: "user", content: .text("Hello"))]
        )
        let body = try JSONCoding.encode(request)
        let (status, json) = await handler.handleMessages(body: body)
        #expect(status.code == 500)
        #expect(json.contains("type"))
    }

    @Test("handleMessages passes temperature and topP through")
    func handleMessagesForwardsParameters() async throws {
        let service = MockHandlerModelService()
        let handler = AnthropicHandler(modelService: service)

        let request = AnthropicModels.MessagesRequest(
            model: "claude-3",
            maxTokens: 512,
            messages: [.init(role: "user", content: .text("Hi"))],
            temperature: 0.5,
            topP: 0.9
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleMessages(body: body)

        let received = await service.lastRequest
        #expect(received?.temperature == 0.5)
        #expect(received?.topP == 0.9)
        #expect(received?.maxTokens == 512)
    }
}

// MARK: - Mock

private actor MockHandlerModelService: ModelService {
    private(set) var lastRequest: OpenAIModels.ChatCompletionRequest?
    let finishReason: String
    let shouldThrow: Bool

    init(finishReason: String = "stop", shouldThrow: Bool = false) {
        self.finishReason = finishReason
        self.shouldThrow = shouldThrow
    }

    func listModels() async -> [ModelInfo] { [] }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        lastRequest = request
        if shouldThrow { throw MockError.intentional }
        return OpenAIModels.ChatCompletionResponse(
            id: "test-id",
            created: 0,
            model: request.model,
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("Hello!")),
                finishReason: finishReason
            )],
            usage: .init(promptTokens: 10, completionTokens: 5, totalTokens: 15)
        )
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

private enum MockError: Error { case intentional }
