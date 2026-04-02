import Testing
import Foundation
import LLMServerModels
import Providers

@Suite("GeminiFormatMapper Tests")
struct GeminiFormatMapperTests {

    // MARK: - openAIToGeminiContents

    @Test("openAIToGeminiContents maps assistant role to model")
    func openAIToGeminiContentsRoleMapping() {
        let request = OpenAIModels.ChatCompletionRequest(
            model: "gemini-2.0-flash",
            messages: [
                .init(role: "user", content: .text("Hello")),
                .init(role: "assistant", content: .text("Hi there")),
                .init(role: "user", content: .text("How are you?")),
            ]
        )

        let contents = GeminiFormatMapper.openAIToGeminiContents(request)

        #expect(contents.count == 3)
        #expect(contents[0].role == "user")
        #expect(contents[0].parts.first?.text == "Hello")
        #expect(contents[1].role == "model")
        #expect(contents[1].parts.first?.text == "Hi there")
        #expect(contents[2].role == "user")
    }

    @Test("openAIToGeminiContents handles multi-part content")
    func openAIToGeminiContentsMultiPart() {
        let request = OpenAIModels.ChatCompletionRequest(
            model: "gemini-2.0-flash",
            messages: [
                .init(role: "user", content: .parts([
                    .init(type: "text", text: "Part A"),
                    .init(type: "text", text: "Part B"),
                ])),
            ]
        )

        let contents = GeminiFormatMapper.openAIToGeminiContents(request)

        #expect(contents.count == 1)
        #expect(contents[0].parts.count == 2)
        #expect(contents[0].parts[0].text == "Part A")
        #expect(contents[0].parts[1].text == "Part B")
    }

    @Test("openAIToGeminiContents handles nil content as empty parts")
    func openAIToGeminiContentsNilContent() {
        let request = OpenAIModels.ChatCompletionRequest(
            model: "gemini-2.0-flash",
            messages: [.init(role: "user", content: nil)]
        )

        let contents = GeminiFormatMapper.openAIToGeminiContents(request)

        #expect(contents[0].parts.isEmpty)
    }

    // MARK: - geminiResponseToOpenAI

    @Test("geminiResponseToOpenAI maps STOP to stop finish reason")
    func geminiResponseToOpenAIStop() {
        let response = GeminiModels.GenerateContentResponse(
            candidates: [.init(
                content: .init(role: "model", parts: [.init(text: "Hello world")]),
                finishReason: "STOP"
            )],
            usageMetadata: .init(promptTokenCount: 5, candidatesTokenCount: 10, totalTokenCount: 15)
        )

        let result = GeminiFormatMapper.geminiResponseToOpenAI(response, model: "gemini-2.0-flash")

        #expect(result.model == "gemini-2.0-flash")
        #expect(result.choices.first?.finishReason == "stop")
        if case .text(let text) = result.choices.first?.message.content {
            #expect(text == "Hello world")
        } else {
            Issue.record("Expected text content")
        }
        #expect(result.usage?.promptTokens == 5)
        #expect(result.usage?.completionTokens == 10)
        #expect(result.usage?.totalTokens == 15)
    }

    @Test("geminiResponseToOpenAI maps non-STOP reason to length")
    func geminiResponseToOpenAIMaxTokens() {
        let response = GeminiModels.GenerateContentResponse(
            candidates: [.init(
                content: .init(role: "model", parts: [.init(text: "...")]),
                finishReason: "MAX_TOKENS"
            )]
        )

        let result = GeminiFormatMapper.geminiResponseToOpenAI(response, model: "gemini-2.0-flash")

        #expect(result.choices.first?.finishReason == "length")
    }

    @Test("geminiResponseToOpenAI handles empty candidates")
    func geminiResponseToOpenAIEmptyCandidates() {
        let response = GeminiModels.GenerateContentResponse(candidates: nil)

        let result = GeminiFormatMapper.geminiResponseToOpenAI(response, model: "gemini-2.0-flash")

        if case .text(let text) = result.choices.first?.message.content {
            #expect(text == "")
        } else {
            Issue.record("Expected empty text content")
        }
    }

    // MARK: - geminiRequestToOpenAI

    @Test("geminiRequestToOpenAI maps system instruction and contents")
    func geminiRequestToOpenAISystemAndContents() {
        let request = GeminiModels.GenerateContentRequest(
            contents: [
                .init(role: "user", parts: [.init(text: "Hello")]),
                .init(role: "model", parts: [.init(text: "Hi")]),
            ],
            systemInstruction: .init(parts: [.init(text: "Be helpful.")]),
            generationConfig: .init(temperature: 0.6, topP: 0.8, maxOutputTokens: 200, stopSequences: ["END"])
        )

        let result = GeminiFormatMapper.geminiRequestToOpenAI(request, model: "gemini-2.0-flash")

        #expect(result.model == "gemini-2.0-flash")
        #expect(result.temperature == 0.6)
        #expect(result.topP == 0.8)
        #expect(result.maxTokens == 200)
        #expect(result.stop == ["END"])

        #expect(result.messages.count == 3)
        #expect(result.messages[0].role == "system")
        if case .text(let text) = result.messages[0].content {
            #expect(text == "Be helpful.")
        } else {
            Issue.record("Expected system text")
        }
        #expect(result.messages[1].role == "user")
        #expect(result.messages[2].role == "assistant")
    }

    @Test("geminiRequestToOpenAI skips empty system instruction")
    func geminiRequestToOpenAINoSystem() {
        let request = GeminiModels.GenerateContentRequest(
            contents: [.init(role: "user", parts: [.init(text: "Hi")])],
            systemInstruction: .init(parts: [.init(text: nil)])
        )

        let result = GeminiFormatMapper.geminiRequestToOpenAI(request, model: "gemini-2.0-flash")

        #expect(result.messages.count == 1)
        #expect(result.messages[0].role == "user")
    }

    // MARK: - openAIToGeminiResponse

    @Test("openAIToGeminiResponse maps stop to STOP")
    func openAIToGeminiResponseStop() {
        let response = OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-1",
            created: 1_000_000,
            model: "gpt-4o",
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("Hello!")),
                finishReason: "stop"
            )],
            usage: .init(promptTokens: 4, completionTokens: 2, totalTokens: 6)
        )

        let result = GeminiFormatMapper.openAIToGeminiResponse(response)

        #expect(result.candidates?.first?.finishReason == "STOP")
        #expect(result.candidates?.first?.content?.parts.first?.text == "Hello!")
        #expect(result.usageMetadata?.promptTokenCount == 4)
        #expect(result.usageMetadata?.candidatesTokenCount == 2)
        #expect(result.usageMetadata?.totalTokenCount == 6)
    }

    @Test("openAIToGeminiResponse maps length to MAX_TOKENS")
    func openAIToGeminiResponseLength() {
        let response = OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-2",
            created: 1_000_000,
            model: "gpt-4o",
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("...")),
                finishReason: "length"
            )],
            usage: nil
        )

        let result = GeminiFormatMapper.openAIToGeminiResponse(response)

        #expect(result.candidates?.first?.finishReason == "MAX_TOKENS")
    }

    @Test("openAIToGeminiResponse handles nil usage")
    func openAIToGeminiResponseNilUsage() {
        let response = OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-3",
            created: 1_000_000,
            model: "gpt-4o",
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("Hi")),
                finishReason: "stop"
            )],
            usage: nil
        )

        let result = GeminiFormatMapper.openAIToGeminiResponse(response)

        #expect(result.usageMetadata == nil)
    }
}
