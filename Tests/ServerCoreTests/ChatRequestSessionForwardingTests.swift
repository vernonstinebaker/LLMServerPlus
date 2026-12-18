import Foundation
import LLMServerModels
import NIOCore
import NIOHTTP1
@testable import ServerCore
import Testing

private actor SessionCapturingService: ModelService {
    private(set) var requests: [OpenAIModels.ChatCompletionRequest] = []

    var lastRequest: OpenAIModels.ChatCompletionRequest? {
        requests.last
    }

    func listModels() async -> [ModelInfo] {
        []
    }

    func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        requests.append(request)
        return OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-1",
            created: 0,
            model: request.model,
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("ok")),
                finishReason: "stop"
            )]
        )
    }

    func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws
        -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        requests.append(request)
        return AsyncThrowingStream { $0.finish() }
    }
}

struct ChatRequestSessionForwardingTests {
    private static let chatBody = Data("""
    {"model": "OpenCode Go/glm-5.3-flash", "messages": [{"role": "user", "content": "hi"}]}
    """.utf8)

    @Test("session header aliases resolve to the same forwarded key")
    func headerAliasesResolve() async {
        let service = SessionCapturingService()
        let handler = OpenAIHandler(modelService: service)
        let (status, _, _) = await handler.handleChatCompletionWithHeaders(
            body: Self.chatBody,
            forwardedSessionID: ConversationSessionHeader.resolve(
                HTTPHeaders([
                    ("content-type", "application/json"),
                    ("x-session-id", "ses_alias_probe")
                ])
            )
        )
        #expect(status == .ok)
        #expect(await service.lastRequest?.forwardedSessionID == "ses_alias_probe")
    }

    @Test("the session headers Command Code reads from coding agents resolve inbound")
    func commandCodeAgentHeadersResolve() async {
        let service = SessionCapturingService()
        let handler = OpenAIHandler(modelService: service)
        let names = [
            "CommandCode-Session-Id",
            "X-Claude-Code-Session-Id",
            "Session-Id",
            "session_id",
            "Agent-Session-Id",
            "X-DeepSeek-Harness-Session-Id"
        ]

        for name in names {
            let (status, _, _) = await handler.handleChatCompletionWithHeaders(
                body: Self.chatBody,
                forwardedSessionID: ConversationSessionHeader.resolve(
                    HTTPHeaders([
                        ("content-type", "application/json"),
                        (name, "ses_agent")
                    ])
                )
            )

            #expect(status == .ok)
            #expect(await service.lastRequest?.forwardedSessionID == "ses_agent", "\(name)")
        }
    }

    @Test("OpenAI chat handler attaches the inbound session header")
    func openAIForwardsSession() async {
        let service = SessionCapturingService()
        let handler = OpenAIHandler(modelService: service)

        let (status, _, _) = await handler.handleChatCompletionWithHeaders(
            body: Self.chatBody,
            forwardedSessionID: "conv-7"
        )

        #expect(status == .ok)
        #expect(await service.lastRequest?.forwardedSessionID == "conv-7")
    }

    @Test("OpenAI chat handler leaves body session_id intact without a header")
    func openAIKeepsBodySession() async throws {
        let service = SessionCapturingService()
        let handler = OpenAIHandler(modelService: service)
        let body = Data("""
        {"model": "m", "messages": [{"role": "user", "content": "hi"}], "session_id": "body-9"}
        """.utf8)

        _ = await handler.handleChatCompletionWithHeaders(body: body)

        let request = try #require(await service.lastRequest)
        #expect(request.forwardedSessionID == nil)
        #expect(request.sessionId == "body-9")
    }

    @Test("Anthropic chat handler attaches the inbound session header")
    func anthropicForwardsSession() async {
        let service = SessionCapturingService()
        let handler = AnthropicHandler(modelService: service)
        let body = Data("""
        {"model": "claude-x", "max_tokens": 16, "messages": [{"role": "user", "content": "hi"}]}
        """.utf8)

        let (status, _, _) = await handler.handleMessages(
            body: body,
            forwardedSessionID: "conv-7"
        )

        #expect(status == .ok)
        #expect(await service.lastRequest?.forwardedSessionID == "conv-7")
    }

    @Test("Gemini chat handler attaches the inbound session header")
    func geminiForwardsSession() async {
        let service = SessionCapturingService()
        let handler = GeminiHandler(modelService: service)
        let body = Data("""
        {"contents": [{"role": "user", "parts": [{"text": "hi"}]}]}
        """.utf8)

        let (status, _, _) = await handler.handleGenerateContent(
            model: "gemini-2.5-pro",
            body: body,
            forwardedSessionID: "conv-7"
        )

        #expect(status == .ok)
        #expect(await service.lastRequest?.forwardedSessionID == "conv-7")
    }
}
