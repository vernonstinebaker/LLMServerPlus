import Foundation
@testable import Inference
import Jinja
import LLMServerModels
import Testing

struct JinjaConversionTests {
    @Test("null converts to .null")
    func nullConverts() {
        let result = JSONValue.null.toJinjaValue()
        #expect(result == .null)
    }

    @Test("bool converts to .boolean")
    func boolConverts() {
        #expect(JSONValue.bool(true).toJinjaValue() == .boolean(true))
        #expect(JSONValue.bool(false).toJinjaValue() == .boolean(false))
    }

    @Test("number converts to .double")
    func numberConverts() {
        #expect(JSONValue.number(3.14).toJinjaValue() == .double(3.14))
    }

    @Test("string converts to .string")
    func stringConverts() {
        #expect(JSONValue.string("hello").toJinjaValue() == .string("hello"))
    }

    @Test("array converts recursively")
    func arrayConverts() {
        let input = JSONValue.array([.string("a"), .bool(true), .null])
        let result = input.toJinjaValue()
        #expect(result == .array([.string("a"), .boolean(true), .null]))
    }

    @Test("object converts recursively")
    func objectConverts() {
        let input = JSONValue.object(["key": .string("value"), "flag": .bool(false)])
        let result = input.toJinjaValue()
        guard case let .object(dict) = result else {
            Issue.record("Expected .object, got \(result)")
            return
        }
        #expect(dict["key"] == .string("value"))
        #expect(dict["flag"] == .boolean(false))
    }

    @Test("nested object with array converts without throwing")
    func nestedSchemaConverts() {
        let parameters = JSONValue.object([
            "type": .string("object"),
            "properties": .object([
                "location": .object([
                    "type": .string("string"),
                    "description": .string("The city")
                ]),
                "unit": .object([
                    "type": .string("string"),
                    "enum": .array([.string("celsius"), .string("fahrenheit")])
                ])
            ]),
            "required": .array([.string("location")])
        ])
        let result = parameters.toJinjaValue()
        guard case let .object(dict) = result else {
            Issue.record("Expected .object")
            return
        }
        #expect(dict["type"] == .string("object"))
    }

    @Test("tokenizerToolSpec produces Jinja.Value for parameters")
    func tokenizerToolSpecParameters() {
        let tool = OpenAIModels.ToolDefinition(
            type: "function",
            function: OpenAIModels.FunctionDef(
                name: "get_weather",
                description: "Get weather",
                parameters: JSONValue.object([
                    "type": .string("object"),
                    "properties": .object([
                        "location": .object(["type": .string("string")])
                    ]),
                    "required": .array([.string("location")])
                ])
            )
        )
        let spec = tool.tokenizerToolSpec()
        guard let functionSpec = spec["function"] as? [String: any Sendable] else {
            Issue.record("Missing function key in spec")
            return
        }
        let parameters = functionSpec["parameters"]
        #expect(parameters is Jinja.Value)
    }

    @Test("Mistral-style loops render concatenated message arrays")
    func mistralStyleLoopRendersConcatenatedMessages() throws {
        let template = try Template(
            "{% for message in loop_messages + [{'role': 'assistant', 'content': 'Continue.'}] %}{{ message['content'] }}{% endfor %}"
        )
        let rendered = try template.render([
            "loop_messages": .array([
                .object([
                    "role": .string("user"),
                    "content": .string("Hello.")
                ])
            ])
        ])

        #expect(rendered == "Hello.Continue.")
    }
}
