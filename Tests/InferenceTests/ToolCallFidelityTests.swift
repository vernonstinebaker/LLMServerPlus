import Foundation
@testable import Inference
import LLMServerModels
import MLXLMCommon
import Testing

struct ToolCallFidelityTests {
    private let allDialects: [ToolCallFormat] = [
        .json, .lfm2, .xmlFunction, .qwen35, .glm4, .gemma, .gemma4,
        .kimiK2, .minimaxM2, .atem, .mistral, .llama3, .gptOSS
    ]

    private let declaredTools = [OpenAIModels.ToolDefinition(
        type: "function",
        function: .init(name: "get_weather", description: nil, parameters: .object([:]))
    )]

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
}
