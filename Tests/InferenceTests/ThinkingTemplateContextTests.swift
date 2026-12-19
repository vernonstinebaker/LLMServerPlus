@testable import Inference
import LLMServerModels
import MLXLMCommon
import Testing

struct ThinkingTemplateContextTests {
    private let tagged = QwenReasoningProtocol.tagged
    private let qwen35 = QwenReasoningProtocol.qwen35

    @Test("An absent preference injects nothing")
    func absentInjectsNothing() {
        #expect(thinkingTemplateContext(thinking: nil, reasoningConfig: qwen35) == nil)
        #expect(thinkingTemplateContext(thinking: nil, reasoningConfig: tagged) == nil)
        #expect(thinkingTemplateContext(thinking: nil, reasoningConfig: nil) == nil)
    }

    @Test("An explicit enable always forwards")
    func enableAlwaysForwards() {
        #expect(thinkingTemplateContext(thinking: .enabled, reasoningConfig: qwen35)?["enable_thinking"] as? Bool ==
            true)
        #expect(thinkingTemplateContext(thinking: .enabled, reasoningConfig: tagged)?["enable_thinking"] as? Bool ==
            true)
        #expect(thinkingTemplateContext(thinking: .enabled, reasoningConfig: nil)?["enable_thinking"] as? Bool == true)
    }

    @Test("A disable is honored only on protocols that declare a budget transition")
    func disableNeedsTransition() {
        let qwen35Context = thinkingTemplateContext(thinking: .disabled, reasoningConfig: qwen35)
        #expect(qwen35Context?["enable_thinking"] as? Bool == false)

        // Qwen4's tagged protocol cannot start from a closed span; the
        // template flag stays at its default instead.
        #expect(thinkingTemplateContext(thinking: .disabled, reasoningConfig: tagged) == nil)
        #expect(thinkingTemplateContext(thinking: .disabled, reasoningConfig: nil) == nil)
    }

    @Test("The tuned KV limit is cleared and direct generation is used for Qwen4 only")
    func tunedKVLimitCarveOut() {
        #expect(MLXGenerationBackend.isQwen4Model(modelName: "mlx-community/Qwen4-35B-A3B-4bit"))
        #expect(MLXGenerationBackend.isQwen4Model(modelName: "qwen4/Qwen4-Next"))
        #expect(!MLXGenerationBackend.isQwen4Model(modelName: "mlx-community/Qwen3.8-27B-4bit"))
        #expect(!MLXGenerationBackend.isQwen4Model(modelName: "mlx-community/Qwen3.6-35B-A3B-4bit"))
        #expect(!MLXGenerationBackend.isQwen4Model(modelName: "mlx-community/Inkling-2-Mini-4bit"))
    }
}
