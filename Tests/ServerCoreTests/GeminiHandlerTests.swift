import Foundation
import Testing
import LLMServerModels
import NIOCore
import NIOHTTP1
@testable import ServerCore

@Suite("GeminiHandler Tests")
struct GeminiHandlerTests {

    // MARK: - handleGenerateContent (non-streaming)

    @Test("handleGenerateContent translates user message and returns text response")
    func handleGenerateContentBasic() async throws {
        let service = MockGeminiModelService()
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hello")])]
        )
        let body = try JSONCoding.encode(request)
        let (status, json) = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        #expect(status.code == 200)

        let received = await service.lastRequest
        #expect(received?.model == "gemini-pro")
        #expect(received?.messages.first?.role == "user")
        if case .text(let t) = received?.messages.first?.content {
            #expect(t == "Hello")
        } else {
            Issue.record("Expected .text content")
        }

        let response = try JSONCoding.decode(GeminiModels.GenerateContentResponse.self, from: Data(json.utf8))
        let text = response.candidates?.first?.content?.parts.first?.text
        #expect(text == "Hello!")
    }

    @Test("handleGenerateContent maps system_instruction to OpenAI system message")
    func handleGenerateContentSystemInstruction() async throws {
        let service = MockGeminiModelService()
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])],
            systemInstruction: GeminiModels.Content(role: nil, parts: [GeminiModels.Part(text: "Be concise.")])
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        let received = await service.lastRequest
        let systemMsg = received?.messages.first { $0.role == "system" }
        #expect(systemMsg != nil)
        if case .text(let t) = systemMsg?.content {
            #expect(t == "Be concise.")
        } else {
            Issue.record("Expected system .text content")
        }
    }

    @Test("handleGenerateContent maps model role to assistant")
    func handleGenerateContentModelRole() async throws {
        let service = MockGeminiModelService()
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [
                GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hello")]),
                GeminiModels.Content(role: "model", parts: [GeminiModels.Part(text: "Hi there")]),
                GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "How are you?")]),
            ]
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        let received = await service.lastRequest
        let roles = received?.messages.map(\.role)
        #expect(roles == ["user", "assistant", "user"])
    }

    @Test("handleGenerateContent maps finish_reason stop to STOP")
    func handleGenerateContentFinishReasonStop() async throws {
        let service = MockGeminiModelService(finishReason: "stop")
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (_, json) = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        let response = try JSONCoding.decode(GeminiModels.GenerateContentResponse.self, from: Data(json.utf8))
        #expect(response.candidates?.first?.finishReason == "STOP")
    }

    @Test("handleGenerateContent maps finish_reason length to MAX_TOKENS")
    func handleGenerateContentFinishReasonLength() async throws {
        let service = MockGeminiModelService(finishReason: "length")
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (_, json) = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        let response = try JSONCoding.decode(GeminiModels.GenerateContentResponse.self, from: Data(json.utf8))
        #expect(response.candidates?.first?.finishReason == "MAX_TOKENS")
    }

    @Test("handleGenerateContent maps usageMetadata from response")
    func handleGenerateContentUsageMetadata() async throws {
        let service = MockGeminiModelService()
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (_, json) = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        let response = try JSONCoding.decode(GeminiModels.GenerateContentResponse.self, from: Data(json.utf8))
        #expect(response.usageMetadata?.promptTokenCount == 10)
        #expect(response.usageMetadata?.candidatesTokenCount == 5)
        #expect(response.usageMetadata?.totalTokenCount == 15)
    }

    @Test("handleGenerateContent forwards generationConfig parameters")
    func handleGenerateContentForwardsConfig() async throws {
        let service = MockGeminiModelService()
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])],
            generationConfig: GeminiModels.GenerationConfig(temperature: 0.3, topP: 0.8, maxOutputTokens: 128)
        )
        let body = try JSONCoding.encode(request)
        _ = await handler.handleGenerateContent(model: "gemini-pro", body: body)

        let received = await service.lastRequest
        #expect(received?.temperature == 0.3)
        #expect(received?.topP == 0.8)
        #expect(received?.maxTokens == 128)
    }

    @Test("handleGenerateContent returns 400 for missing body")
    func handleGenerateContentMissingBody() async {
        let handler = GeminiHandler(modelService: MockGeminiModelService())
        let (status, json) = await handler.handleGenerateContent(model: "gemini-pro", body: nil)
        #expect(status.code == 400)
        #expect(json.contains("Missing request body"))
    }

    @Test("handleGenerateContent returns 400 for invalid body")
    func handleGenerateContentInvalidBody() async {
        let handler = GeminiHandler(modelService: MockGeminiModelService())
        let (status, _) = await handler.handleGenerateContent(model: "gemini-pro", body: Data("{}".utf8))
        #expect(status.code == 400)
    }

    @Test("handleGenerateContent returns 500 on service error")
    func handleGenerateContentServiceError() async throws {
        let service = MockGeminiModelService(shouldThrow: true)
        let handler = GeminiHandler(modelService: service)

        let request = GeminiModels.GenerateContentRequest(
            contents: [GeminiModels.Content(role: "user", parts: [GeminiModels.Part(text: "Hi")])]
        )
        let body = try JSONCoding.encode(request)
        let (status, _) = await handler.handleGenerateContent(model: "gemini-pro", body: body)
        #expect(status.code == 500)
    }
}

// MARK: - Mock

private actor MockGeminiModelService: ModelService {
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
        if shouldThrow { throw MockGeminiError.intentional }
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

private enum MockGeminiError: Error { case intentional }
