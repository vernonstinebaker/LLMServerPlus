import Foundation
import LLMServerModels
import Providers
import Testing

struct AnthropicFormatMapperTests {
    // MARK: - openAIRequestToAnthropic

    @Test("openAIRequestToAnthropic extracts system prompt and maps fields")
    func openAIRequestToAnthropicSystemAndMessages() throws {
        let request = OpenAIModels.ChatCompletionRequest(
            model: "claude-sonnet-4-5",
            messages: [
                .init(role: "system", content: .text("Be concise.")),
                .init(role: "user", content: .text("Hello"))
            ],
            maxTokens: 512,
            temperature: 0.5,
            topP: 0.9,
            topK: 19,
            stop: ["STOP"]
        )

        let result = try AnthropicFormatMapper.openAIRequestToAnthropic(request, stream: false)

        #expect(result.model == "claude-sonnet-4-5")
        #expect(result.maxTokens == 512)
        #expect(result.temperature == 0.5)
        #expect(result.topP == 0.9)
        #expect(result.topK == 19)
        #expect(result.stopSequences == ["STOP"])
        #expect(result.stream == false)

        if case let .text(text) = result.system {
            #expect(text == "Be concise.")
        } else {
            Issue.record("Expected system to be text")
        }

        #expect(result.messages.count == 1)
        #expect(result.messages[0].role == "user")
        if case let .text(content) = result.messages[0].content {
            #expect(content == "Hello")
        } else {
            Issue.record("Expected user message content to be text")
        }
    }

    @Test("openAIRequestToAnthropic concatenates multiple system messages")
    func openAIRequestToAnthropicMultipleSystem() throws {
        let request = OpenAIModels.ChatCompletionRequest(
            model: "claude-sonnet-4-5",
            messages: [
                .init(role: "system", content: .text("Rule one.")),
                .init(role: "system", content: .text("Rule two.")),
                .init(role: "user", content: .text("Hi"))
            ],
            maxTokens: 256
        )

        let result = try AnthropicFormatMapper.openAIRequestToAnthropic(request, stream: true)

        if case let .text(text) = result.system {
            #expect(text.contains("Rule one."))
            #expect(text.contains("Rule two."))
        } else {
            Issue.record("Expected system to be text")
        }
        #expect(result.stream == true)
        #expect(result.messages.count == 1)
    }

    @Test("openAIRequestToAnthropic defaults maxTokens to 1024 when nil")
    func openAIRequestToAnthropicDefaultMaxTokens() throws {
        let request = OpenAIModels.ChatCompletionRequest(
            model: "claude-sonnet-4-5",
            messages: [.init(role: "user", content: .text("Hi"))]
        )

        let result = try AnthropicFormatMapper.openAIRequestToAnthropic(request, stream: false)

        #expect(result.maxTokens == 1024)
    }

    // MARK: - anthropicResponseToOpenAI

    @Test("anthropicResponseToOpenAI maps end_turn to stop")
    func anthropicResponseToOpenAIEndTurn() {
        let response = AnthropicModels.MessagesResponse(
            id: "msg_1",
            content: [.text(.init(text: "Hello there"))],
            model: "claude-sonnet-4-5",
            stopReason: "end_turn",
            usage: .init(inputTokens: 10, outputTokens: 5)
        )

        let result = AnthropicFormatMapper.anthropicResponseToOpenAI(response, model: "claude-sonnet-4-5")

        #expect(result.model == "claude-sonnet-4-5")
        #expect(result.choices.first?.finishReason == "stop")
        #expect(result.usage?.promptTokens == 10)
        #expect(result.usage?.completionTokens == 5)
        #expect(result.usage?.totalTokens == 15)

        if case let .text(text) = result.choices.first?.message.content {
            #expect(text == "Hello there")
        } else {
            Issue.record("Expected text content")
        }
    }

    @Test("anthropicResponseToOpenAI maps max_tokens to length")
    func anthropicResponseToOpenAIMaxTokens() {
        let response = AnthropicModels.MessagesResponse(
            id: "msg_2",
            content: [.text(.init(text: "..."))],
            model: "claude-sonnet-4-5",
            stopReason: "max_tokens",
            usage: .init(inputTokens: 1, outputTokens: 300)
        )

        let result = AnthropicFormatMapper.anthropicResponseToOpenAI(response, model: "claude-sonnet-4-5")

        #expect(result.choices.first?.finishReason == "length")
    }

    @Test("anthropicResponseToOpenAI handles nil stop reason as stop")
    func anthropicResponseToOpenAINilStopReason() {
        let response = AnthropicModels.MessagesResponse(
            id: "msg_3",
            content: [],
            model: "claude-sonnet-4-5",
            stopReason: nil,
            usage: .init(inputTokens: 0, outputTokens: 0)
        )

        let result = AnthropicFormatMapper.anthropicResponseToOpenAI(response, model: "claude-sonnet-4-5")

        #expect(result.choices.first?.finishReason == "stop")
    }

    // MARK: - anthropicRequestToOpenAI

    @Test("anthropicRequestToOpenAI prepends system as system role message")
    func anthropicRequestToOpenAISystem() {
        let request = AnthropicModels.MessagesRequest(
            model: "claude-sonnet-4-5",
            maxTokens: 256,
            messages: [.init(role: "user", content: .text("Hi"))],
            system: .text("You are helpful."),
            temperature: 0.7,
            topK: 41
        )

        let result = AnthropicFormatMapper.anthropicRequestToOpenAI(request)

        #expect(result.model == "claude-sonnet-4-5")
        #expect(result.maxTokens == 256)
        #expect(result.temperature == 0.7)
        #expect(result.topK == 41)
        #expect(result.messages.count == 2)
        #expect(result.messages[0].role == "system")
        if case let .text(text) = result.messages[0].content {
            #expect(text == "You are helpful.")
        } else {
            Issue.record("Expected system text")
        }
        #expect(result.messages[1].role == "user")
    }

    @Test("anthropicRequestToOpenAI maps system blocks to joined text")
    func anthropicRequestToOpenAISystemBlocks() {
        let request = AnthropicModels.MessagesRequest(
            model: "claude-sonnet-4-5",
            maxTokens: 128,
            messages: [.init(role: "user", content: .text("Hi"))],
            system: .blocks([
                .init(text: "Block one."),
                .init(text: "Block two.")
            ])
        )

        let result = AnthropicFormatMapper.anthropicRequestToOpenAI(request)

        if case let .text(text) = result.messages[0].content {
            #expect(text.contains("Block one."))
            #expect(text.contains("Block two."))
        } else {
            Issue.record("Expected system text from blocks")
        }
    }

    @Test("anthropicRequestToOpenAI without system produces no system message")
    func anthropicRequestToOpenAINoSystem() {
        let request = AnthropicModels.MessagesRequest(
            model: "claude-sonnet-4-5",
            maxTokens: 128,
            messages: [.init(role: "user", content: .text("Hi"))]
        )

        let result = AnthropicFormatMapper.anthropicRequestToOpenAI(request)

        #expect(result.messages.count == 1)
        #expect(result.messages[0].role == "user")
    }

    // MARK: - openAIResponseToAnthropic

    @Test("openAIResponseToAnthropic maps stop to end_turn")
    func openAIResponseToAnthropicStopReason() {
        let response = OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-1",
            created: 1_000_000,
            model: "gpt-4o",
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("Hello")),
                finishReason: "stop"
            )],
            usage: .init(promptTokens: 5, completionTokens: 3, totalTokens: 8)
        )
        let request = AnthropicModels.MessagesRequest(
            model: "claude-sonnet-4-5",
            maxTokens: 256,
            messages: [.init(role: "user", content: .text("Hi"))]
        )

        let result = AnthropicFormatMapper.openAIResponseToAnthropic(response, request: request)

        #expect(result.stopReason == "end_turn")
        #expect(result.usage.inputTokens == 5)
        #expect(result.usage.outputTokens == 3)

        guard case let .text(tb) = result.content.first else {
            Issue.record("Expected text content block")
            return
        }
        #expect(tb.text == "Hello")
    }

    @Test("openAIResponseToAnthropic maps length to max_tokens")
    func openAIResponseToAnthropicLength() {
        let response = OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-2",
            created: 1_000_000,
            model: "gpt-4o",
            choices: [.init(
                index: 0,
                message: .init(role: "assistant", content: .text("...")),
                finishReason: "length"
            )],
            usage: nil
        )
        let request = AnthropicModels.MessagesRequest(
            model: "claude-sonnet-4-5",
            maxTokens: 256,
            messages: [.init(role: "user", content: .text("Hi"))]
        )

        let result = AnthropicFormatMapper.openAIResponseToAnthropic(response, request: request)

        #expect(result.stopReason == "max_tokens")
    }

    @Test("openAIResponseToAnthropic maps tool_calls to tool_use")
    func openAIResponseToAnthropicToolCalls() {
        let response = OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-3",
            created: 1_000_000,
            model: "gpt-4o",
            choices: [.init(
                index: 0,
                message: .init(
                    role: "assistant",
                    content: nil,
                    toolCalls: [.init(
                        id: "call_abc",
                        function: .init(name: "get_weather", arguments: "{\"city\":\"NYC\"}")
                    )]
                ),
                finishReason: "tool_calls"
            )],
            usage: nil
        )
        let request = AnthropicModels.MessagesRequest(
            model: "claude-sonnet-4-5",
            maxTokens: 256,
            messages: [.init(role: "user", content: .text("Weather?"))]
        )

        let result = AnthropicFormatMapper.openAIResponseToAnthropic(response, request: request)

        #expect(result.stopReason == "tool_use")
        guard case let .toolUse(tu) = result.content.first else {
            Issue.record("Expected toolUse block")
            return
        }
        #expect(tu.id == "call_abc")
        #expect(tu.name == "get_weather")
    }
}
