import Foundation
import Testing
import LLMServerModels
import Providers

@Suite("GeminiProvider Tests")
struct GeminiProviderTests {
    @Test("completeChat forwards generation config")
    func completeChatForwardsGenerationConfig() async throws {
        let payloadBox = LockedData()
        let transport = TestHTTPTransport(
            dataHandler: { request in
                await payloadBox.set(request.httpBody)
                let response = HTTPURLResponse(url: try #require(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
                let body = #"{"candidates":[{"content":{"parts":[{"text":"ok"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":1,"candidatesTokenCount":2,"totalTokenCount":3}}"#.data(using: .utf8)!
                return (body, response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )

        let provider = GeminiProvider(baseURL: "https://example.com/v1beta", apiKey: "secret", transport: transport)
        let request = OpenAIModels.ChatCompletionRequest(
            model: "gemini-2.0-flash",
            messages: [OpenAIModels.ChatMessage(role: "user", content: .text("Hi"))],
            maxTokens: 111,
            temperature: 0.3,
            topP: 0.7,
            stop: ["DONE"]
        )
        _ = try await provider.completeChat(request: request)

        let payload = try #require(await payloadBox.get())
        let json = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        let generationConfig = try #require(json["generationConfig"] as? [String: Any])
        let maxOutputTokens = generationConfig["maxOutputTokens"] as? Int
        let temperature = generationConfig["temperature"] as? Double
        let topP = generationConfig["topP"] as? Double
        let stopSequences = generationConfig["stopSequences"] as? [String]
        #expect(maxOutputTokens == 111)
        #expect(temperature == 0.3)
        #expect(topP == 0.7)
        #expect(stopSequences == ["DONE"])
    }

    @Test("streamChat emits converted OpenAI chunks")
    func streamChatEmitsOpenAIChunks() async throws {
        let response = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let lines = [
                    "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"Hello\"}]}}]}",
                    "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\" world\"}]}}]}"
                ]
                let stream = AsyncThrowingStream<String, Error> { continuation in
                    for line in lines { continuation.yield(line) }
                    continuation.finish()
                }
                return (stream, response)
            }
        )

        let provider = GeminiProvider(baseURL: "https://example.com/v1beta", apiKey: "secret", transport: transport)
        let request = OpenAIModels.ChatCompletionRequest(
            model: "gemini-2.0-flash",
            messages: [OpenAIModels.ChatMessage(role: "user", content: .text("Hi"))]
        )
        let stream = try await provider.streamChat(request: request)
        var contents: [String] = []
        for try await chunk in stream {
            if let content = chunk.choices.first?.delta.content {
                contents.append(content)
            }
        }

        #expect(contents == ["Hello", " world"])
    }
}

private actor LockedData {
    private var value: Data?

    func set(_ value: Data?) {
        self.value = value
    }

    func get() -> Data? {
        value
    }
}
