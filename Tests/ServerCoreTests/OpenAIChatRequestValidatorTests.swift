import Foundation
import LLMServerModels
@testable import ServerCore
import Testing

struct OpenAIChatRequestValidatorTests {
    private let sampleTools: [OpenAIModels.ToolDefinition] = [
        .init(function: .init(name: "eat", description: "Eat food")),
        .init(function: .init(name: "post_chat", description: "Send chat"))
    ]

    @Test("rejects tool_choice required with nil or empty tools")
    func rejectsRequiredWithoutTools() {
        let nilTools = OpenAIModels.ChatCompletionRequest(
            model: "m",
            messages: [.init(role: "user", content: .text("hi"))],
            toolChoice: .required
        )
        let emptyTools = OpenAIModels.ChatCompletionRequest(
            model: "m",
            messages: [.init(role: "user", content: .text("hi"))],
            tools: [],
            toolChoice: .required
        )
        #expect(OpenAIChatRequestValidator.validate(nilTools) != nil)
        #expect(OpenAIChatRequestValidator.validate(emptyTools) != nil)
    }

    @Test("rejects named tool_choice referencing an undeclared tool")
    func rejectsUnknownNamedTool() {
        let request = OpenAIModels.ChatCompletionRequest(
            model: "m",
            messages: [.init(role: "user", content: .text("hi"))],
            tools: sampleTools,
            toolChoice: .specific(.init(function: .init(name: "nonexistent_tool")))
        )
        #expect(OpenAIChatRequestValidator.validate(request) != nil)
    }

    @Test("rejects tool definitions with wrong type or empty/whitespace function name")
    func rejectsMalformedToolDefinitions() {
        let badType = OpenAIModels.ChatCompletionRequest(
            model: "m",
            messages: [.init(role: "user", content: .text("hi"))],
            tools: [.init(type: "not_a_function", function: .init(name: "eat"))]
        )
        let emptyName = OpenAIModels.ChatCompletionRequest(
            model: "m",
            messages: [.init(role: "user", content: .text("hi"))],
            tools: [.init(type: "function", function: .init(name: "   "))]
        )
        #expect(OpenAIChatRequestValidator.validate(badType) != nil)
        #expect(OpenAIChatRequestValidator.validate(emptyName) != nil)
    }

    @Test("accepts valid auto, none, required, and declared specific tool_choice")
    func acceptsValidConfigurations() {
        let cases: [OpenAIModels.ToolChoice] = [
            .auto,
            .none,
            .required,
            .specific(.init(function: .init(name: "post_chat")))
        ]
        for choice in cases {
            let request = OpenAIModels.ChatCompletionRequest(
                model: "m",
                messages: [.init(role: "user", content: .text("hi"))],
                tools: sampleTools,
                toolChoice: choice
            )
            #expect(OpenAIChatRequestValidator.validate(request) == nil)
        }
    }
}
