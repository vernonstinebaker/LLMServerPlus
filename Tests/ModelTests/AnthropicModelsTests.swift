import Testing
import Foundation
import LLMServerModels

@Suite("Anthropic Models Tests")
struct AnthropicModelsTests {
    @Test("MessagesRequest decode")
    func decodeRequest() throws {
        let json = """
        {
            "model": "claude-sonnet-4-20250514",
            "max_tokens": 1024,
            "messages": [{"role": "user", "content": "Hello"}]
        }
        """.data(using: .utf8)!
        let req = try JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: json)
        #expect(req.model == "claude-sonnet-4-20250514")
        #expect(req.maxTokens == 1024)
        #expect(req.messages.count == 1)
    }

    @Test("MessagesRequest with system string")
    func systemString() throws {
        let json = """
        {
            "model": "claude-sonnet-4-20250514",
            "max_tokens": 1024,
            "system": "You are helpful.",
            "messages": [{"role": "user", "content": "Hi"}]
        }
        """.data(using: .utf8)!
        let req = try JSONCoding.decode(AnthropicModels.MessagesRequest.self, from: json)
        if case .text(let t) = req.system {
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
            usage: AnthropicModels.Usage(inputTokens: 10, outputTokens: 5, cacheCreationInputTokens: nil, cacheReadInputTokens: nil)
        )
        let data = try JSONCoding.encode(response)
        let decoded = try JSONCoding.decode(AnthropicModels.MessagesResponse.self, from: data)
        #expect(decoded.id == "msg_123")
        #expect(decoded.usage.outputTokens == 5)
    }

    @Test("MessageContent text variant")
    func textContent() throws {
        let json = """
        {"role": "user", "content": "Hello"}
        """.data(using: .utf8)!
        let msg = try JSONCoding.decode(AnthropicModels.Message.self, from: json)
        if case .text(let t) = msg.content {
            #expect(t == "Hello")
        } else {
            Issue.record("Expected .text content")
        }
    }

    @Test("ToolChoice decode variants")
    func toolChoiceDecode() throws {
        let autoData = #"{"type":"auto"}"#.data(using: .utf8)!
        let auto = try JSONCoding.decode(AnthropicModels.ToolChoice.self, from: autoData)
        if case .auto = auto { } else { Issue.record("Expected .auto") }

        let anyData = #"{"type":"any"}"#.data(using: .utf8)!
        let any = try JSONCoding.decode(AnthropicModels.ToolChoice.self, from: anyData)
        if case .any = any { } else { Issue.record("Expected .any") }

        let noneData = #"{"type":"none"}"#.data(using: .utf8)!
        let none = try JSONCoding.decode(AnthropicModels.ToolChoice.self, from: noneData)
        if case .none = none { } else { Issue.record("Expected .none") }

        let specificJSON = #"{"type":"tool","name":"my_tool"}"#.data(using: .utf8)!
        let specific = try JSONCoding.decode(AnthropicModels.ToolChoice.self, from: specificJSON)
        if case .specific(let s) = specific {
            #expect(s.name == "my_tool")
        } else { Issue.record("Expected .specific") }
    }

    @Test("ContentBlock decodes unknown type without failing")
    func unknownContentBlock() throws {
        let json = #"{"type":"custom_block"}"#.data(using: .utf8)!
        let block = try JSONCoding.decode(AnthropicModels.ContentBlock.self, from: json)

        if case .unknown(let type) = block {
            #expect(type == "custom_block")
        } else {
            Issue.record("Expected unknown content block")
        }
    }
}
