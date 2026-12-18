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
        #expect(request.value(forHTTPHeaderField: "CommandCode-Session-Id") == "conv-7")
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
        #expect(request.value(forHTTPHeaderField: "CommandCode-Session-Id") == "body-9")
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
        #expect(requests[0].value(forHTTPHeaderField: "CommandCode-Session-Id") == first)
        #expect(requests[1].value(forHTTPHeaderField: "CommandCode-Session-Id") == first)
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

    @Test("A configured CommandCode-Session-Id is pinned; the session header still resolves")
    func configuredCommandCodeHeaderIsPinned() async throws {
        let capture = RequestCapture()
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "k",
            headers: ["commandcode-session-id": "pinned-cc"],
            transport: Self.failingTransport(capture)
        )

        _ = try? await provider.completeChat(request: Self.chatRequest(forwarded: "conv-7"))

        let request = try #require(await capture.last())
        let pinned = (request.allHTTPHeaderFields ?? [:]).filter {
            $0.key.caseInsensitiveCompare("CommandCode-Session-Id") == .orderedSame
        }
        #expect(Array(pinned.values) == ["pinned-cc"])
        #expect(request.value(forHTTPHeaderField: "x-opencode-session") == "conv-7")
    }

    @Test("A pinned x-opencode-session leaves CommandCode-Session-Id resolved per conversation")
    func pinnedSessionHeaderLeavesCommandCodeResolved() async throws {
        let capture = RequestCapture()
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "k",
            headers: ["x-opencode-session": "pinned"],
            transport: Self.failingTransport(capture)
        )

        _ = try? await provider.completeChat(request: Self.chatRequest(forwarded: "conv-7"))

        let request = try #require(await capture.last())
        #expect(request.value(forHTTPHeaderField: "x-opencode-session") == "pinned")
        #expect(request.value(forHTTPHeaderField: "CommandCode-Session-Id") == "conv-7")
    }

    @Test("Unusable session ids reach Command Code as the stable derived key")
    func unusableSessionIDsAreReplaced() async {
        let capture = RequestCapture()
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "k",
            transport: Self.failingTransport(capture)
        )
        let overlong = String(repeating: "x", count: ConversationSessionKey.commandCodeMaxSessionIDLength + 1)

        _ = try? await provider.completeChat(request: Self.chatRequest(forwarded: "conv-é"))
        _ = try? await provider.completeChat(request: Self.chatRequest(forwarded: overlong))
        _ = try? await provider.completeChat(request: Self.chatRequest())

        let requests = await capture.requests
        #expect(requests.count == 3)
        let derived = ConversationSessionKey.derived(for: Self.chatRequest())
        for request in requests {
            #expect(request.value(forHTTPHeaderField: "CommandCode-Session-Id") == derived)
        }
        #expect(requests[0].value(forHTTPHeaderField: "x-opencode-session") == "conv-é")
    }

    @Test("A maximal session id reaches Command Code unchanged")
    func maximalSessionIDPassesThrough() async throws {
        let capture = RequestCapture()
        let provider = OpenAIProvider(
            baseURL: "https://example.com/v1",
            apiKey: "k",
            transport: Self.failingTransport(capture)
        )
        let longest = String(repeating: "s", count: ConversationSessionKey.commandCodeMaxSessionIDLength)

        _ = try? await provider.completeChat(request: Self.chatRequest(forwarded: longest))

        let request = try #require(await capture.last())
        #expect(request.value(forHTTPHeaderField: "CommandCode-Session-Id") == longest)
    }

    @Test("OpenAI-compatible streaming chat carries the same Command Code session id")
    func openAIStreamingCarriesCommandCodeSession() async throws {
        let capture = RequestCapture()
        let transport = TestHTTPTransport(
            dataHandler: { _ in throw URLError(.badURL) },
            streamHandler: { request in
                await capture.record(request)
                throw URLError(.badServerResponse)
            }
        )
        let provider = OpenAIProvider(
            baseURL: "https://api.commandcode.ai/provider/v1",
            apiKey: "k",
            name: "Command Code",
            transport: transport
        )

        _ = try? await provider.streamChat(request: Self.chatRequest(forwarded: "conv-7"))

        let request = try #require(await capture.last())
        #expect(request.url?.path.hasSuffix("/chat/completions") == true)
        #expect(request.value(forHTTPHeaderField: "x-opencode-session") == "conv-7")
        #expect(request.value(forHTTPHeaderField: "CommandCode-Session-Id") == "conv-7")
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
        #expect(request.value(forHTTPHeaderField: "CommandCode-Session-Id") == nil)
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
        #expect(request.value(forHTTPHeaderField: "CommandCode-Session-Id") == "conv-7")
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
        #expect(request.value(forHTTPHeaderField: "CommandCode-Session-Id") == "conv-7")
    }
}
