import Foundation
import Testing
import Inference
import LLMServerModels

@Suite("ToolDetection Tests")
struct ToolDetectionTests {
    private func tool(_ name: String) -> OpenAIModels.ToolDefinition {
        .init(function: .init(name: name, description: "Test tool", parameters: .object([:])))
    }

    @Test("detects plain JSON tool call")
    func detectsPlainJSON() {
        let text = #"Sure! {"name":"get_weather","arguments":{"city":"London"}}"#
        let result = ToolDetection.detectInlineToolCall(in: text, tools: [tool("get_weather")])
        #expect(result?.0 == "get_weather")
        #expect(result?.1.contains("London") == true)
    }

    @Test("detects XML wrapped tool call")
    func detectsWrappedXML() {
        let text = #"<tool_call>{"name":"search","arguments":{"q":"hello"}}</tool_call>"#
        let result = ToolDetection.detectInlineToolCall(in: text, tools: [tool("search")])
        #expect(result?.0 == "search")
        #expect(result?.1.contains("hello") == true)
    }

    @Test("ignores unclosed tool call block")
    func ignoresUnclosedXML() {
        let text = #"<tool_call>{"name":"search","arguments":{"q":"hello"}}"#
        let result = ToolDetection.detectInlineToolCall(in: text, tools: [tool("search")])
        #expect(result == nil)
    }

    @Test("detects alternative XML attributes format")
    func detectsAttributeXML() {
        let text = """
        <tool_call>
        <function=search_graph>
        <parameter=query>
        [\"swift\"]
        </parameter>
        </function>
        </tool_call>
        """
        let result = ToolDetection.detectInlineToolCall(in: text, tools: [tool("search_graph")])
        #expect(result?.0 == "search_graph")
        #expect(result?.1.contains("swift") == true)
    }

    @Test("returns nil for unknown tool in plain JSON path")
    func ignoresUnknownPlainJSONTool() {
        let text = #"{"name":"unknown_tool","arguments":{}}"#
        let result = ToolDetection.detectInlineToolCall(in: text, tools: [tool("known_tool")])
        #expect(result == nil)
    }

    @Test("rejects unknown tool inside explicit XML wrapper")
    func rejectsUnknownToolInWrappedXML() {
        let text = #"<tool_call>{"name":"unknown_tool","arguments":{}}</tool_call>"#
        let result = ToolDetection.detectInlineToolCall(in: text, tools: [tool("known_tool")])
        #expect(result == nil)
    }
}
