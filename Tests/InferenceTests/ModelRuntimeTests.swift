import Foundation
import LLMServerModels
import Testing
@testable import Inference

@Suite("ModelRuntime Tests")
struct ModelRuntimeTests {
    @Test("vision model detection checks config hints")
    func detectsVisionModel() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let config = #"{"architectures":["Qwen3_5ForConditionalGeneration"],"vision_config":{}}"#
        try config.write(to: directory.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        #expect(ModelRuntime.isVisionModel(at: directory))
    }

    @Test("non vision model detection returns false")
    func detectsTextOnlyModel() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let config = #"{"architectures":["Phi3ForCausalLM"]}"#
        try config.write(to: directory.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        #expect(!ModelRuntime.isVisionModel(at: directory))
    }

    @Test("prefix hash is stable and sensitive to tool names")
    func prefixHashStability() {
        let a = ModelRuntime.computePrefixHash(systemContent: "hello", toolNames: ["a", "b"])
        let b = ModelRuntime.computePrefixHash(systemContent: "hello", toolNames: ["b", "a"])
        let c = ModelRuntime.computePrefixHash(systemContent: "hello", toolNames: ["a"])
        #expect(a == b)
        #expect(a != c)
    }

    @Test("vision model detection checks image token hint")
    func detectsVisionModelFromImageToken() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let config = #"{"architectures":["SomeTextModel"],"image_token_id":123}"#
        try config.write(to: directory.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        #expect(ModelRuntime.isVisionModel(at: directory))
    }

    @Test("chat mapping preserves tool call transcript markers")
    func chatMappingPreservesToolTranscript() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(
                role: "assistant",
                content: .text(""),
                toolCalls: [
                    .init(id: "call_1", function: .init(name: "lookup_weather", arguments: #"{"city":"SF"}"#))
                ]
            ),
            .init(role: "tool", content: .text("sunny"), toolCallId: "call_1")
        ]

        let mapped = ModelRuntime.mapOpenAIChatToMLX(messages)
        #expect(mapped.count == 2)
        #expect(mapped[0].content.contains("<tool_calls>") == true)
        #expect(mapped[0].content.contains("lookup_weather") == true)
        #expect(mapped[1].content.contains("<tool_call_id>call_1</tool_call_id>") == true)
    }

    @Test("cacheLimitForLoad returns min of model size and system max")
    func cacheLimitForLoad() {
        let smallModel: Int64 = 2 * 1024 * 1024 * 1024
        let largeSystem = 8 * 1024 * 1024 * 1024
        #expect(ModelRuntime.cacheLimitForLoad(weightsSizeBytes: smallModel, systemMax: largeSystem) == Int(smallModel))

        let largeModel: Int64 = 16 * 1024 * 1024 * 1024
        let smallSystem = 4 * 1024 * 1024 * 1024
        #expect(ModelRuntime.cacheLimitForLoad(weightsSizeBytes: largeModel, systemMax: smallSystem) == smallSystem)
    }

    @Test("prepareForModelSwitch is safe across sequential model names")
    func prepareForModelSwitchIsSafe() async {
        let runtime = ModelRuntime()
        await runtime.prepareForModelSwitch(to: "model-a")
        await runtime.prepareForModelSwitch(to: "model-b")
        await runtime.prepareForModelSwitch(to: "model-b")
        await runtime.prepareForModelSwitch(to: "model-c")
    }

}
