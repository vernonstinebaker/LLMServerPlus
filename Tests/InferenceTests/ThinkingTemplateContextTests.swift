@testable import Inference
import Jinja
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

    @Test("reasoning_effort forwards without injecting enable_thinking false for Qwen4")
    func reasoningEffortForwardsSafely() {
        let taggedDisabled = thinkingTemplateContext(
            thinking: .disabled,
            reasoningConfig: tagged,
            reasoningEffort: "low"
        )
        #expect(taggedDisabled?["reasoning_effort"] as? String == "low")
        #expect(taggedDisabled?["enable_thinking"] == nil)

        let taggedAbsent = thinkingTemplateContext(
            thinking: nil,
            reasoningConfig: tagged,
            reasoningEffort: "low"
        )
        #expect(taggedAbsent?["reasoning_effort"] as? String == "low")
        #expect(taggedAbsent?["enable_thinking"] == nil)

        let taggedEnabled = thinkingTemplateContext(
            thinking: .enabled,
            reasoningConfig: tagged,
            reasoningEffort: "low"
        )
        #expect(taggedEnabled?["enable_thinking"] as? Bool == true)
        #expect(taggedEnabled?["reasoning_effort"] as? String == "low")

        let qwen35Disabled = thinkingTemplateContext(
            thinking: .disabled,
            reasoningConfig: qwen35,
            reasoningEffort: "low"
        )
        #expect(qwen35Disabled?["enable_thinking"] as? Bool == false)
        #expect(qwen35Disabled?["reasoning_effort"] as? String == "low")

        #expect(thinkingTemplateContext(thinking: nil, reasoningConfig: tagged, reasoningEffort: "") == nil)
        #expect(thinkingTemplateContext(thinking: .disabled, reasoningConfig: tagged, reasoningEffort: "") == nil)
    }

    @Test("reasoning_effort renders Qwen4 low effort with an open think span")
    func reasoningEffortRendersQwen4TemplateSnippet() throws {
        let snippet = """
        {%- set enable_thinking = enable_thinking | default(none) -%}
        {%- set reasoning_effort = reasoning_effort | default(none) -%}
        {%- if reasoning_effort is not none and reasoning_effort not in ('xhigh', 'high', 'low', 'off') -%}
            {{- raise_exception('Unexpected reasoning effort') -}}
        {%- endif -%}
        {%- if enable_thinking is none -%}
            {%- set effort = reasoning_effort if reasoning_effort is not none else 'high' -%}
        {%- elif enable_thinking -%}
            {%- if reasoning_effort == 'off' -%}
                {{- raise_exception('Conflicting thinking settings') -}}
            {%- endif -%}
            {%- set effort = reasoning_effort if reasoning_effort is not none else 'high' -%}
        {%- else -%}
            {%- if reasoning_effort is not none and reasoning_effort != 'off' -%}
                {{- raise_exception('Conflicting thinking settings') -}}
            {%- endif -%}
            {%- set effort = 'off' -%}
        {%- endif -%}
        {{- 'Reasoning effort is set to ' + effort + '.<think>' -}}
        {%- if effort == 'off' -%}{{- '</think>' -}}{%- endif -%}
        """
        let template = try Template(snippet)
        let context = try #require(thinkingTemplateContext(
            thinking: .disabled,
            reasoningConfig: tagged,
            reasoningEffort: "low"
        ))
        let jinjaContext = try context.mapValues { try Value(any: $0) }
        let rendered = try template.render(jinjaContext)
        #expect(rendered == "Reasoning effort is set to low.<think>")
    }

    @Test("The tuned KV limit is cleared and direct generation is used for Qwen4 only")
    func tunedKVLimitCarveOut() {
        #expect(MLXGenerationBackend.isQwen4Model(modelName: "mlx-community/Qwen4-35B-A3B-4bit"))
        #expect(MLXGenerationBackend.isQwen4Model(modelName: "qwen4/Qwen4-Next"))
        #expect(!MLXGenerationBackend.isQwen4Model(modelName: "mlx-community/Qwen3.8-27B-4bit"))
        #expect(!MLXGenerationBackend.isQwen4Model(modelName: "mlx-community/Qwen3.6-35B-A3B-4bit"))
        #expect(!MLXGenerationBackend.isQwen4Model(modelName: "mlx-community/Inkling-2-Mini-4bit"))
    }

    @Test("ToolChoice.required maps to .required and distinguishes preamble cache keys")
    func toolChoiceRequiredMappingAndCacheKey() {
        #expect(OpenAIModels.ToolChoice.required.runtimeChoice == .required)
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "post_chat"))
        let autoKey = PreambleCacheKey.make(
            modelName: "qwen4", instructions: "Sys", tools: [tool], toolChoice: .auto, additionalContext: nil
        )
        let requiredKey = PreambleCacheKey.make(
            modelName: "qwen4", instructions: "Sys", tools: [tool], toolChoice: .required, additionalContext: nil
        )
        let namedKey = PreambleCacheKey.make(
            modelName: "qwen4",
            instructions: "Sys",
            tools: [tool],
            toolChoice: .function("post_chat"),
            additionalContext: nil
        )
        #expect(autoKey != requiredKey)
        #expect(requiredKey != namedKey)
        #expect(autoKey != namedKey)
    }

    @Test("applyingToolChoiceDirective injects system directives only for required and named tool_choice")
    func applyingToolChoiceDirectiveBehavior() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("Base system.")),
            .init(role: "user", content: .text("Status?"))
        ]
        #expect(applyingToolChoiceDirective(to: messages, toolChoice: .auto).map(\.textContent) == messages
            .map(\.textContent))
        #expect(applyingToolChoiceDirective(to: messages, toolChoice: ToolChoiceOption.none)
            .map(\.textContent) == messages
            .map(\.textContent))
        #expect(applyingToolChoiceDirective(to: messages, toolChoice: nil).map(\.textContent) == messages
            .map(\.textContent))

        let required = applyingToolChoiceDirective(to: messages, toolChoice: .required)
        #expect(required.count == 2)
        #expect(required[0].textContent.contains("Base system."))
        #expect(required[0].textContent.contains("must call one of the provided tools"))

        let named = applyingToolChoiceDirective(
            to: [.init(role: "user", content: .text("Hi"))],
            toolChoice: .function("post_chat")
        )
        #expect(named.count == 2)
        #expect(named[0].role == "system")
        #expect(named[0].textContent.contains("post_chat"))

        let developerMessages: [OpenAIModels.ChatMessage] = [
            .init(role: "developer", content: .text("Base developer policy.")),
            .init(role: "user", content: .text("Status?"))
        ]
        let developerRequired = applyingToolChoiceDirective(to: developerMessages, toolChoice: .required)
        #expect(developerRequired.count == 2)
        #expect(developerRequired[0].role == "developer")
        #expect(developerRequired[0].textContent.contains("Base developer policy."))
        #expect(developerRequired[0].textContent.contains("must call one of the provided tools"))
    }

    @Test("effectiveReasoningEffort defaults Qwen4 tool-bearing requests to low unless explicit or tool_choice none")
    func effectiveReasoningEffortDefaults() {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "gather"))
        let qwen4 = "mlx-community/Qwen4-35B-A3B-4bit"
        let qwen38 = "mlx-community/Qwen3.8-27B-4bit"

        #expect(MLXGenerationBackend.effectiveReasoningEffort(
            modelName: qwen4, tools: [tool], toolChoice: .auto, explicit: nil
        ) == "low")
        #expect(MLXGenerationBackend.effectiveReasoningEffort(
            modelName: qwen4, tools: [tool], toolChoice: nil, explicit: nil
        ) == "low")
        #expect(MLXGenerationBackend.effectiveReasoningEffort(
            modelName: qwen4, tools: [tool], toolChoice: .required, explicit: nil
        ) == "low")
        #expect(MLXGenerationBackend.effectiveReasoningEffort(
            modelName: qwen4, tools: [tool], toolChoice: .function("gather"), explicit: nil
        ) == "low")
        #expect(MLXGenerationBackend.effectiveReasoningEffort(
            modelName: qwen4, tools: [], toolChoice: nil, explicit: nil
        ) == nil)
        #expect(MLXGenerationBackend.effectiveReasoningEffort(
            modelName: qwen4, tools: [tool], toolChoice: .some(.none), explicit: nil
        ) == nil)
        #expect(MLXGenerationBackend.effectiveReasoningEffort(
            modelName: qwen4, tools: [tool], toolChoice: .auto, explicit: "high"
        ) == "high")
        #expect(MLXGenerationBackend.effectiveReasoningEffort(
            modelName: qwen4, tools: [tool], toolChoice: .required, explicit: "xhigh"
        ) == "xhigh")
        #expect(MLXGenerationBackend.effectiveReasoningEffort(
            modelName: qwen38, tools: [tool], toolChoice: .auto, explicit: nil
        ) == nil)
    }

    @Test("effectiveThinkingBudgetTokens caps Qwen4 tool-bearing turns safely")
    func effectiveThinkingBudgetTokensDefaults() {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "gather"))
        let qwen4 = "mlx-community/Qwen4-35B-A3B-4bit"
        let qwen38 = "mlx-community/Qwen3.8-27B-4bit"

        #expect(MLXGenerationBackend.effectiveThinkingBudgetTokens(
            modelName: qwen4, tools: [tool], toolChoice: .auto, maxTokens: 1024, explicit: nil
        ) == 512)
        #expect(MLXGenerationBackend.effectiveThinkingBudgetTokens(
            modelName: qwen4, tools: [tool], toolChoice: .auto, maxTokens: 768, explicit: nil
        ) == 384)
        #expect(MLXGenerationBackend.effectiveThinkingBudgetTokens(
            modelName: qwen4, tools: [tool], toolChoice: .auto, maxTokens: 512, explicit: nil
        ) == nil)
        #expect(MLXGenerationBackend.effectiveThinkingBudgetTokens(
            modelName: qwen4, tools: [tool], toolChoice: .auto, maxTokens: 1024, explicit: 200
        ) == 200)
        #expect(MLXGenerationBackend.effectiveThinkingBudgetTokens(
            modelName: qwen4, tools: [tool], toolChoice: .some(.none), maxTokens: 1024, explicit: nil
        ) == nil)
        #expect(MLXGenerationBackend.effectiveThinkingBudgetTokens(
            modelName: qwen38, tools: [tool], toolChoice: .auto, maxTokens: 1024, explicit: nil
        ) == nil)
    }

    @Test("mapOpenAIChatToMLX maps developer role to system and preserves other roles")
    func developerRoleMapsToSystem() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "developer", content: .text("Follow policy.")),
            .init(role: "system", content: .text("Be concise.")),
            .init(role: "user", content: .text("Hello")),
            .init(role: "assistant", content: .text("Hi")),
            .init(role: "tool", content: .text("ok"), toolCallId: "c1")
        ]

        let mapped = mapOpenAIChatToMLX(messages)
        #expect(mapped.map(\.role) == [.system, .system, .user, .assistant, .tool])
        #expect(mapped[0].content == "Follow policy.")
    }
}
