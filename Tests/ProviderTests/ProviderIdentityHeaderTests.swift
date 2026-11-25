import Foundation
import LLMServerModels
import Providers
import Testing

private actor RequestCapture {
    private(set) var requests: [URLRequest] = []

    func record(_ request: URLRequest) {
        requests.append(request)
    }

    func last() -> URLRequest? {
        requests.last
    }
}

struct ProviderIdentityHeaderTests {
    private static func chatRequest(
        model: String = "glm-5.3-flash",
        forwarded: String? = nil,
        bodySessionID: String? = nil
    ) -> OpenAIModels.ChatCompletionRequest {
        OpenAIModels.ChatCompletionRequest(
            model: model,
            messages: [.init(role: "user", content: .text("hi"))],
            sessionId: bodySessionID,
            forwardedSessionID: forwarded
        )
    }

    private static func failingTransport(_ capture: RequestCapture) -> TestHTTPTransport {
        TestHTTPTransport(
            dataHandler: { request in
                await capture.record(request)
                guard let url = request.url else { throw URLError(.badURL) }
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: 500,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (Data(), response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )
    }

    @Test("OpenAI-compatible chat sends own user agent and forwarded session")
    func openAISendsForwardedSession() async throws {
        let capture = RequestCapture()
        let provider = OpenAIProvider(
            baseURL: "https://opencode.ai/inference/go/v1",
            apiKey: "oc_sk_test",
            name: "OpenCode Go",
            transport: Self.failingTransport(capture)
        )

        _ = try? await provider.completeChat(request: Self.chatRequest(forwarded: "conv-7"))

        let request = try #require(await capture.last())
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("llmserverplus/") == true)
        #expect(request.value(forHTTPHeaderField: "x-opencode-session") == "conv-7")
    }

    @Test("OpenAI-compatible chat falls back to body session_id")
    func openAIBodySessionFallback() async throws {
        let capture = RequestCapture()
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "k",
            transport: Self.failingTransport(capture)
        )

        _ = try? await provider.completeChat(request: Self.chatRequest(bodySessionID: "body-9"))

        let request = try #require(await capture.last())
        #expect(request.value(forHTTPHeaderField: "x-opencode-session") == "body-9")
    }

    @Test("OpenAI-compatible chat derives a stable key when no session is supplied")
    func openAIDerivedSessionFallback() async {
        let capture = RequestCapture()
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "k",
            transport: Self.failingTransport(capture)
        )

        _ = try? await provider.completeChat(request: Self.chatRequest())
        _ = try? await provider.completeChat(request: Self.chatRequest())

        let requests = await capture.requests
        #expect(requests.count == 2)
        let first = requests[0].value(forHTTPHeaderField: "x-opencode-session")
        let second = requests[1].value(forHTTPHeaderField: "x-opencode-session")
        #expect(first?.hasPrefix("llmserverplus-") == true)
        #expect(first == second)
    }

    @Test("Configured headers override the default UA and pin the session")
    func configuredHeadersWin() async throws {
        let capture = RequestCapture()
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "k",
            headers: [
                "User-Agent": "my-coding-agent/1.0",
                "x-opencode-session": "pinned"
            ],
            transport: Self.failingTransport(capture)
        )

        _ = try? await provider.completeChat(request: Self.chatRequest(forwarded: "conv-7"))

        let request = try #require(await capture.last())
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "my-coding-agent/1.0")
        #expect(request.value(forHTTPHeaderField: "x-opencode-session") == "pinned")
    }

    @Test("Model listing sends the default UA but no session header")
    func modelListHasIdentityOnly() async throws {
        let capture = RequestCapture()
        let provider = OpenAIProvider(
            baseURL: "https://opencode.ai/inference/go/v1",
            apiKey: "oc_sk_test",
            transport: Self.failingTransport(capture),
            modelListTransport: Self.failingTransport(capture)
        )

        _ = try? await provider.listModels()

        let request = try #require(await capture.last())
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("llmserverplus/") == true)
        #expect(request.value(forHTTPHeaderField: "x-opencode-session") == nil)
    }

    @Test("Model listing maps vendor capabilities and limit.context")
    func modelListMapsCapabilities() async throws {
        let transport = TestHTTPTransport(
            dataHandler: { request in
                guard let url = request.url else { throw URLError(.badURL) }
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                let body = Data("""
                {
                  "object": "list",
                  "data": [{
                    "id": "glm-5.3-flash",
                    "limit": {"context": 1000000},
                    "capabilities": {"tools": {"supported": true}, "reasoning": {"supported": true}}
                  }]
                }
                """.utf8)
                return (body, response)
            },
            streamHandler: { _ in throw ProviderError.notImplemented }
        )
        let provider = OpenAIProvider(
            baseURL: "https://opencode.ai/inference/go/v1",
            apiKey: "oc_sk_test",
            transport: transport,
            modelListTransport: transport
        )

        let models = try await provider.listModels()

        let model = try #require(models.first)
        #expect(model.id == "openai/glm-5.3-flash")
        #expect(model.contextLength == 1_000_000)
        #expect(model.capabilities.toolCalling)
        #expect(model.capabilities.thinking)
    }

    @Test("Anthropic-compatible chat sends own user agent and forwarded session")
    func anthropicSendsIdentity() async throws {
        let capture = RequestCapture()
        let provider = AnthropicProvider(
            baseURL: "https://api.anthropic.com/v1",
            apiKey: "sk-ant",
            transport: Self.failingTransport(capture)
        )

        _ = try? await provider.completeChat(request: Self.chatRequest(forwarded: "conv-7"))

        let request = try #require(await capture.last())
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("llmserverplus/") == true)
        #expect(request.value(forHTTPHeaderField: "x-opencode-session") == "conv-7")
    }

    @Test("Gemini-compatible chat sends own user agent and forwarded session")
    func geminiSendsIdentity() async throws {
        let capture = RequestCapture()
        let provider = GeminiProvider(
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            apiKey: "key",
            transport: Self.failingTransport(capture)
        )

        _ = try? await provider.completeChat(request: Self.chatRequest(forwarded: "conv-7"))

        let request = try #require(await capture.last())
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("llmserverplus/") == true)
        #expect(request.value(forHTTPHeaderField: "x-opencode-session") == "conv-7")
    }
}
