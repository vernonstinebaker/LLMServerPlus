import Foundation
import LLMServerModels
import Testing

struct AnthropicModelsTests {
    @Test("MessagesRequest decode")
    func decodeRequest() throws {
        let json = Data("""
        {
            "model": "claude-sonnet-4-20250514",
            "max_tokens": 1024,
            "top_k": 17,
            "messages": [{"role": "user", "content": "Hello"}]
        }
        """.utf8)
        let req = try JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: json)
        #expect(req.model == "claude-sonnet-4-20250514")
        #expect(req.maxTokens == 1024)
        #expect(req.messages.count == 1)
        #expect(req.topK == 17)
    }

    @Test("MessagesRequest with system string")
    func systemString() throws {
        let json = Data("""
        {
            "model": "claude-sonnet-4-20250514",
            "max_tokens": 1024,
            "system": "You are helpful.",
            "messages": [{"role": "user", "content": "Hi"}]
        }
        """.utf8)
        let req = try JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: json)
        if case let .text(t) = req.system {
            #expect(t == "You are helpful.")
        } else {
            Issue.record("Expected .text system content")
        }
    }

    @Test("MessagesResponse encode/decode round-trip")
    func roundTripResponse() throws {
        let response = AnthropicModels.MessagesResponse(
            id: "msg_123",
            type: "message",
            role: "assistant",
            content: [.text(AnthropicModels.ContentBlock.TextBlock(type: "text", text: "Hello!"))],
            model: "claude-sonnet-4-20250514",
            stopReason: "end_turn",
            stopSequence: nil,
            usage: AnthropicModels.Usage(
                inputTokens: 10,
                outputTokens: 5,
                cacheCreationInputTokens: nil,
                cacheReadInputTokens: nil
            )
        )
        let data = try JSONCoding.encode(response)
        let decoded = try JSONCoding.decode(AnthropicModels.MessagesResponse.self, from: data)
        #expect(decoded.id == "msg_123")
        #expect(decoded.usage.outputTokens == 5)
    }

    @Test("MessageContent text variant")
    func textContent() throws {
        let json = Data("""
        {"role": "user", "content": "Hello"}
        """.utf8)
        let msg = try JSONCoding.decode(AnthropicModels.Message.self, from: json)
        if case let .text(t) = msg.content {
            #expect(t == "Hello")
        } else {
            Issue.record("Expected .text content")
        }
    }

    @Test("ToolChoice decode variants")
    func toolChoiceDecode() throws {
        let autoData = Data(#"{"type":"auto"}"#.utf8)
        let auto = try JSONCoding.decode(AnthropicModels.ToolChoice.self, from: autoData)
        if case .auto = auto { } else {
            Issue.record("Expected .auto")
        }

        let anyData = Data(#"{"type":"any"}"#.utf8)
        let any = try JSONCoding.decode(AnthropicModels.ToolChoice.self, from: anyData)
        if case .any = any { } else {
            Issue.record("Expected .any")
        }

        let noneData = Data(#"{"type":"none"}"#.utf8)
        let none = try JSONCoding.decode(AnthropicModels.ToolChoice.self, from: noneData)
        if case .none = none { } else {
            Issue.record("Expected .none")
        }

        let specificJSON = Data(#"{"type":"tool","name":"my_tool"}"#.utf8)
        let specific = try JSONCoding.decode(AnthropicModels.ToolChoice.self, from: specificJSON)
        if case let .specific(s) = specific {
            #expect(s.name == "my_tool")
        } else {
            Issue.record("Expected .specific")
        }
    }

    @Test("ContentBlock decodes unknown type without failing")
    func unknownContentBlock() throws {
        let json = Data(#"{"type":"custom_block"}"#.utf8)
        let block = try JSONCoding.decode(AnthropicModels.ContentBlock.self, from: json)

        if case let .unknown(type) = block {
            #expect(type == "custom_block")
        } else {
            Issue.record("Expected unknown content block")
        }
    }
}
