import Foundation
import LLMServerModels
import Providers
import Testing

struct GeminiProviderTests {
    @Test("completeChat forwards generation config")
    func completeChatForwardsGenerationConfig() async throws {
        let payloadBox = LockedData()
        let transport = TestHTTPTransport(
            dataHandler: { request in
                await payloadBox.set(request.httpBody)
                let response = try HTTPURLResponse(
                    url: #require(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                let body = Data(
                    #"{"candidates":[{"content":{"parts":[{"text":"ok"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":1,"candidatesTokenCount":2,"totalTokenCount":3}}"#
                        .utf8
                )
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

    @Test("streamNormalizedEvents emits reasoning for thought:true parts and content for regular parts")
    func streamNormalizedEventsEmitsReasoningForThoughtParts() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let lines = [
                    "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"Let me think.\",\"thought\":true}]}}]}",
                    "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"The answer is 42.\"}]},\"finishReason\":\"STOP\"}]}"
                ]
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, response)
            }
        )

        let provider = GeminiProvider(baseURL: "https://example.com/v1beta", apiKey: "secret", transport: transport)
        let stream = try await provider.streamNormalizedEvents(request: .init(
            model: "gemini-2.0-flash-thinking-exp",
            messages: [.init(role: "user", content: .text("What is 6*7?"))]
        ))

        var events: [NormalizedStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        #expect(events.contains(.reasoning("Let me think.")))
        #expect(events.contains(.content("The answer is 42.")))
        #expect(events.contains(.finish(reason: "stop")))
    }

    @Test("default streamChat suppresses thought:true parts from forwarded chunks")
    func streamChatSuppressesThoughtParts() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let lines = [
                    "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"Let me think about this.\",\"thought\":true}]}}]}",
                    "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"The answer is 42.\"}]},\"finishReason\":\"STOP\"}]}"
                ]
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
                    continuation.finish()
                }
                return (stream, response)
            }
        )

        let provider = GeminiProvider(baseURL: "https://example.com/v1beta", apiKey: "secret", transport: transport)
        let request = OpenAIModels.ChatCompletionRequest(
            model: "gemini-2.0-flash-thinking-exp",
            messages: [OpenAIModels.ChatMessage(role: "user", content: .text("What is 6*7?"))]
        )
        let stream = try await provider.streamChat(request: request)
        var contents: [String] = []
        for try await chunk in stream {
            if let content = chunk.choices.first?.delta.content {
                contents.append(content)
            }
        }

        #expect(contents == ["The answer is 42."])
    }

    @Test("thought:true part wire shape carries thought boolean field")
    func thoughtPartWireShape() throws {
        let rawPartJSON = Data("""
        {"text":"Let me reason through this.","thought":true}
        """.utf8)
        let json = try #require(try JSONSerialization.jsonObject(with: rawPartJSON) as? [String: Any])
        #expect(json["text"] as? String == "Let me reason through this.")
        #expect(json["thought"] as? Bool == true)
    }

    @Test("GeminiModels.Part decodes thought field")
    func geminiPartDecodesThoughtField() throws {
        let rawPartJSON = Data("""
        {"text":"Let me reason through this.","thought":true}
        """.utf8)
        let part = try JSONCoding.decode(GeminiModels.Part.self, from: rawPartJSON)
        #expect(part.text == "Let me reason through this.")
        #expect(part.thought == true)
    }

    @Test("streamChat emits converted OpenAI chunks")
    func streamChatEmitsOpenAIChunks() async throws {
        let url = try #require(URL(string: "https://example.com"))
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw ProviderError.notImplemented },
            streamHandler: { _ in
                let lines = [
                    "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"Hello\"}]}}]}",
                    "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\" world\"}]}}]}"
                ]
                let stream = AsyncThrowingStream<Data, Error> { continuation in
                    for line in lines {
                        continuation.yield(Data(line.utf8))
                    }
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
