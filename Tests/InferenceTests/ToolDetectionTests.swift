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

    @Test("detects GLM-style tool call with no arguments")
    func detectsGLMStyleNoArgs() {
        let text = "<tool_call>vikunja_list_projects</tool_call>"
        let result = ToolDetection.detectInlineToolCall(in: text, tools: [tool("vikunja_list_projects")])
        #expect(result?.0 == "vikunja_list_projects")
        #expect(result?.1 == "{}")
    }

    @Test("detects GLM-style tool call with arg_key/arg_value pairs")
    func detectsGLMStyleWithArgs() {
        let text = "<tool_call>get_weather<arg_key>city</arg_key><arg_value>London</arg_value></tool_call>"
        let result = ToolDetection.detectInlineToolCall(in: text, tools: [tool("get_weather")])
        #expect(result?.0 == "get_weather")
        let args = result?.1 ?? ""
        #expect(args.contains("city"))
        #expect(args.contains("London"))
    }

    @Test("detects GLM-style tool call with multiple arg pairs")
    func detectsGLMStyleMultipleArgs() {
        let text = "<tool_call>search<arg_key>query</arg_key><arg_value>swift</arg_value><arg_key>limit</arg_key><arg_value>10</arg_value></tool_call>"
        let result = ToolDetection.detectInlineToolCall(in: text, tools: [tool("search")])
        #expect(result?.0 == "search")
        let args = result?.1 ?? ""
        #expect(args.contains("query"))
        #expect(args.contains("swift"))
        #expect(args.contains("limit"))
        #expect(args.contains("10"))
    }

    @Test("rejects GLM-style with unknown tool name")
    func rejectsGLMStyleUnknownTool() {
        let text = "<tool_call>unknown_tool</tool_call>"
        let result = ToolDetection.detectInlineToolCall(in: text, tools: [tool("known_tool")])
        #expect(result == nil)
    }
}
