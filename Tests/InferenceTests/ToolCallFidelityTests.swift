import Foundation
@testable import Inference
import Jinja
import LLMServerModels
import MLXLMCommon
import Testing

struct ToolCallFidelityTests {
    private struct ManageChestItem: Decodable, Equatable {
        let item: String
        let count: Int
    }

    private struct ManageChestOptions: Decodable, Equatable {
        let slot: Int
        let force: Bool
    }

    private struct ManageChestArguments: Decodable, Equatable {
        let x: Int
        let y: Int
        let z: Int
        let dry_run: Bool
        let items: [ManageChestItem]
        let options: ManageChestOptions
        let label: String
    }

    private let allDialects: [ToolCallFormat] = [
        .json, .lfm2, .xmlFunction, .qwen35, .glm4, .gemma, .gemma4,
        .kimiK2, .minimaxM2, .atem, .mistral, .llama3, .gptOSS
    ]

    private let declaredTools = [OpenAIModels.ToolDefinition(
        type: "function",
        function: .init(name: "get_weather", description: nil, parameters: .object([:]))
    )]

    private let manageChestTools = [OpenAIModels.ToolDefinition(
        type: "function",
        function: .init(
            name: "manage_chest",
            description: "Move items into or out of a chest",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "x": .object(["type": .string("integer")]),
                    "y": .object(["type": .string("integer")]),
                    "z": .object(["type": .string("integer")]),
                    "dry_run": .object(["type": .string("boolean")]),
                    "items": .object([
                        "type": .string("array"),
                        "items": .object([
                            "type": .string("object"),
                            "properties": .object([
                                "item": .object(["type": .string("string")]),
                                "count": .object(["type": .string("integer")])
                            ]),
                            "required": .array([.string("item"), .string("count")])
                        ])
                    ]),
                    "options": .object([
                        "type": .string("object"),
                        "properties": .object([
                            "slot": .object(["type": .string("integer")]),
                            "force": .object(["type": .string("boolean")])
                        ])
                    ]),
                    "label": .object(["type": .string("string")]),
                    "note": .object([
                        "type": .array([.string("string"), .string("null")]),
                        "default": .null
                    ]),
                    "ratio": .object([
                        "type": .string("number"),
                        "default": .number(0.5)
                    ])
                ]),
                "required": .array([.string("x"), .string("y"), .string("z"), .string("items")])
            ])
        )
    )]

    private let manageChestXML = """
    <tool_call>
    <function=manage_chest>
    <parameter=x>
    10
    </parameter>
    <parameter=y>
    64
    </parameter>
    <parameter=z>
    -5
    </parameter>
    <parameter=dry_run>
    true
    </parameter>
    <parameter=items>
    [{"item": "cobblestone", "count": 16}]
    </parameter>
    <parameter=options>
    {"slot": 2, "force": false}
    </parameter>
    <parameter=label>
    123
    </parameter>
    </function>
    </tool_call>
    """

    private func expectedManageChestArguments() -> ManageChestArguments {
        ManageChestArguments(
            x: 10,
            y: 64,
            z: -5,
            dry_run: true,
            items: [ManageChestItem(item: "cobblestone", count: 16)],
            options: ManageChestOptions(slot: 2, force: false),
            label: "123"
        )
    }

    private func parseManageChestArguments(tools: [[String: any Sendable]]?) throws -> ManageChestArguments {
        let processor = ToolCallProcessor(format: .xmlFunction, tools: tools)
        _ = processor.processChunk(manageChestXML)
        processor.processEOS()
        let call = try #require(processor.toolCalls.first)
        #expect(call.function.name == "manage_chest")
        let data = try JSONSerialization.data(withJSONObject: call.function.arguments.mapValues(\.anyValue))
        return try JSONDecoder().decode(ManageChestArguments.self, from: data)
    }

    @Test("empty tools adds no stop frames")
    func emptyToolsAddsNothing() {
        for dialect in allDialects {
            let result = effectiveStopSequences([], tools: [], toolCallFormat: dialect)
            #expect(result.isEmpty)
        }
    }

    @Test("every resolved dialect contributes its closing frame")
    func resolvedDialectContributesFrame() {
        for dialect in allDialects {
            let result = effectiveStopSequences([], tools: declaredTools, toolCallFormat: dialect)
            if dialect.closingStopStrings.isEmpty {
                #expect(result.isEmpty, "\(dialect) has no literal frame")
            } else {
                #expect(dialect.closingStopStrings.isSubset(of: Set(result)), "\(dialect) missing its frame")
            }
        }
    }

    @Test("nil dialect falls back to the legacy qwen frames")
    func nilDialectLegacyFallback() {
        let result = effectiveStopSequences([], tools: declaredTools, toolCallFormat: nil)
        #expect(Set(result) == ["</tool_call>", "</function>"])
    }

    @Test("existing stop sequences are preserved")
    func existingSequencesPreserved() {
        let result = effectiveStopSequences(["STOP"], tools: declaredTools, toolCallFormat: .json)
        #expect(result.contains("STOP"))
    }

    @Test("capability resolution agrees across fixture kinds")
    func capabilityResolutionFixtures() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // none-of-the-above: no resolution
        #expect(ToolCallFormat.resolved(forTokenizerDirectory: dir) == nil)

        // declared tool_parser_type resolves
        let declared = dir.appendingPathComponent("declared", isDirectory: true)
        try FileManager.default.createDirectory(at: declared, withIntermediateDirectories: true)
        try Data(#"{"tool_parser_type": "qwen3_xml"}"#.utf8)
            .write(to: declared.appendingPathComponent("tokenizer_config.json"))
        #expect(ToolCallFormat.resolved(forTokenizerDirectory: declared) != nil)

        // template signature resolves
        let templated = dir.appendingPathComponent("templated", isDirectory: true)
        try FileManager.default.createDirectory(at: templated, withIntermediateDirectories: true)
        try Data(#"{"chat_template": "{% if tools %}<arg_key>{% endif %}"}"#.utf8)
            .write(to: templated.appendingPathComponent("tokenizer_config.json"))
        #expect(ToolCallFormat.resolved(forTokenizerDirectory: templated) != nil)
    }

    @Test("XML tool-call parameters coerce to native JSON types with validation schemas")
    func xmlToolCallParametersCoercedWithValidationSchemas() throws {
        let schemas = makeToolValidationSchemas(tools: manageChestTools, toolChoice: .auto)
        let parsed = try parseManageChestArguments(tools: schemas)
        #expect(parsed == expectedManageChestArguments())
    }

    @Test("XML tool-call parameters coerce and render in Jinja with template schemas")
    func xmlToolCallParametersCoercedWithTemplateSchemas() throws {
        let schemas = try #require(makeToolTemplateSchemas(tools: manageChestTools, toolChoice: .auto))
        let jinjaTools = try schemas.map { try Value(any: $0) }
        #expect(jinjaTools.count == 1)
        let parsed = try parseManageChestArguments(tools: schemas)
        #expect(parsed == expectedManageChestArguments())
    }

    @Test("toolSchemaSpec preserves NSNull, Int, and Double for schema validation")
    func toolSchemaSpecPreservesNativeTypes() throws {
        let spec = manageChestTools[0].toolSchemaSpec()
        let function = try #require(spec["function"] as? [String: any Sendable])
        let parameters = try #require(function["parameters"] as? [String: any Sendable])
        let properties = try #require(parameters["properties"] as? [String: any Sendable])
        let note = try #require(properties["note"] as? [String: any Sendable])
        let ratio = try #require(properties["ratio"] as? [String: any Sendable])
        #expect(note["default"] is NSNull)
        #expect(ratio["default"] as? Double == 0.5)
        #expect(JSONValue.number(16).toSendableValue() as? Int == 16)
        #expect(JSONValue.number(0.5).toSendableValue() as? Double == 0.5)
    }

    @Test("makeToolValidationSchemas respects toolChoice none and function filtering")
    func toolValidationSchemasRespectToolChoice() {
        #expect(makeToolValidationSchemas(tools: manageChestTools, toolChoice: ToolChoiceOption.none) == nil)
        #expect(makeToolValidationSchemas(tools: manageChestTools, toolChoice: .function("missing")) == nil)
        #expect(makeToolValidationSchemas(tools: manageChestTools, toolChoice: .function("manage_chest"))?.count == 1)
    }

    @Test("makeTokenizerTools alone leaves XML parameters as strings because parameters is Jinja.Value")
    func tokenizerToolsAloneBypassXMLCoercion() throws {
        let tokenizerTools = makeTokenizerTools(tools: manageChestTools, toolChoice: .auto)
        let processor = ToolCallProcessor(format: .xmlFunction, tools: tokenizerTools)
        _ = processor.processChunk(manageChestXML)
        processor.processEOS()
        let call = try #require(processor.toolCalls.first)
        #expect(call.function.arguments["x"]?.anyValue as? String == "10")
        #expect(call.function.arguments["items"]?.anyValue is String)
    }
}
