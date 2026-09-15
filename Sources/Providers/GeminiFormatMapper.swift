import Foundation
import LLMServerModels

public enum GeminiFormatMapper {
    /// Builds the upstream `GenerateContentRequest` from an OpenAI-shaped
    /// request. System messages become `systemInstruction` (never user turns),
    /// tools become function declarations, and controls the Gemini API cannot
    /// express are rejected with a structured capability error.
    /// Controls the generateContent API cannot express; rejected with a
    /// structured capability error instead of being silently dropped.
    private static func validateSupportedControls(_ request: OpenAIModels.ChatCompletionRequest) throws {
        let penalties: [(value: Double?, name: String)] = [
            (request.repetitionPenalty, "repetition_penalty"),
            (request.presencePenalty, "presence_penalty"),
            (request.frequencyPenalty, "frequency_penalty")
        ]
        for penalty in penalties where penalty.value != nil {
            throw RemoteCapabilityError(
                provider: "gemini",
                capability: penalty.name,
                reason: "the generateContent API has no penalty controls"
            )
        }
        if let logprobs = request.logprobs, logprobs, let topLogprobs = request.topLogprobs, topLogprobs > 0 {
            throw RemoteCapabilityError(
                provider: "gemini",
                capability: "logprobs",
                reason: "the generateContent API has no logprob return option"
            )
        }
    }

    public static func openAIToGeminiRequest(
        _ request: OpenAIModels.ChatCompletionRequest
    ) throws -> GeminiModels.GenerateContentRequest {
        try validateSupportedControls(request)

        var systemTexts: [String] = []
        var contents: [GeminiModels.Content] = []
        for msg in request.messages {
            let text: String = switch msg.content {
            case let .text(t): t
            case let .parts(p): p.compactMap(\.text).joined(separator: "\n")
            case .none: ""
            }
            if msg.role == "system" {
                systemTexts.append(text)
            } else {
                let role = msg.role == "assistant" ? "model" : "user"
                contents.append(GeminiModels.Content(role: role, parts: [GeminiModels.Part(text: text)]))
            }
        }

        let systemInstruction: GeminiModels.Content? = systemTexts.isEmpty
            ? nil
            : GeminiModels.Content(role: nil, parts: [GeminiModels.Part(text: systemTexts.joined(separator: "\n"))])

        let tools: [GeminiModels.Tool]? = request.tools.map { toolDefs in
            [GeminiModels.Tool(functionDeclarations: toolDefs.map { def in
                GeminiModels.FunctionDeclaration(
                    name: def.function.name,
                    description: def.function.description,
                    parameters: def.function.parameters
                )
            })]
        }

        let toolConfig: GeminiModels.ToolConfig? = request.toolChoice.map { choice in
            switch choice {
            case .auto: .init(functionCallingConfig: .init(mode: "AUTO"))
            case .none: .init(functionCallingConfig: .init(mode: "NONE"))
            case .required: .init(functionCallingConfig: .init(mode: "ANY"))
            case let .specific(specific):
                .init(functionCallingConfig: .init(mode: "ANY", allowedFunctionNames: [specific.function.name]))
            }
        }

        var generationConfig = GeminiModels.GenerationConfig(
            temperature: request.temperature,
            topP: request.topP,
            maxOutputTokens: request.maxTokens,
            stopSequences: request.stop
        )
        if let topK = request.topK {
            generationConfig = generationConfig.with(topK: topK)
        }

        return GeminiModels.GenerateContentRequest(
            contents: contents,
            systemInstruction: systemInstruction,
            generationConfig: generationConfig,
            tools: tools,
            toolConfig: toolConfig
        )
    }

    public static func openAIToGeminiContents(_ request: OpenAIModels.ChatCompletionRequest) -> [GeminiModels.Content] {
        request.messages.map { msg in
            let parts: [GeminiModels.Part] = switch msg.content {
            case let .text(t):
                [GeminiModels.Part(text: t)]
            case let .parts(p):
                p.map { GeminiModels.Part(text: $0.text ?? "") }
            case .none:
                []
            }
            let role = msg.role == "assistant" ? "model" : "user"
            return GeminiModels.Content(role: role, parts: parts)
        }
    }

    public static func geminiResponseToOpenAI(
        _ response: GeminiModels.GenerateContentResponse,
        model: String
    ) -> OpenAIModels.ChatCompletionResponse {
        let parts = response.candidates?.first?.content?.parts ?? []
        let text = parts.compactMap(\.text).joined()
        let finishReason = response.candidates?.first?.finishReason ?? "STOP"
        let openAIFinish = finishReason == "STOP" ? "stop" : "length"

        let toolCalls: [OpenAIModels.ToolCall]? = parts.compactMap { part in
            part.functionCall.map { call in
                OpenAIModels.ToolCall(
                    id: "call_\(call.name)",
                    function: OpenAIModels.FunctionCall(name: call.name, arguments: call.args ?? "{}")
                )
            }
        }
        let message: OpenAIModels.ChatMessage = toolCalls?.isEmpty == false
            ? OpenAIModels.ChatMessage(role: "assistant", content: .text(text), toolCalls: toolCalls)
            : OpenAIModels.ChatMessage(role: "assistant", content: .text(text))

        return OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-\(UUID().uuidString.prefix(8))",
            created: Int64(Date().timeIntervalSince1970),
            model: model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: message,
                finishReason: toolCalls?.isEmpty == false ? "tool_calls" : openAIFinish
            )],
            usage: response.usageMetadata.map { u in
                OpenAIModels.Usage(
                    promptTokens: u.promptTokenCount ?? 0,
                    completionTokens: u.candidatesTokenCount ?? 0,
                    totalTokens: u.totalTokenCount ?? 0
                )
            }
        )
    }

    public static func geminiRequestToOpenAI(
        _ request: GeminiModels.GenerateContentRequest,
        model: String
    ) -> OpenAIModels.ChatCompletionRequest {
        var messages: [OpenAIModels.ChatMessage] = []

        if let systemInstruction = request.systemInstruction {
            let text = systemInstruction.parts.compactMap(\.text).joined(separator: "\n")
            if !text.isEmpty {
                messages.append(OpenAIModels.ChatMessage(role: "system", content: .text(text)))
            }
        }

        for content in request.contents {
            let text = content.parts.compactMap(\.text).joined(separator: "\n")
            let role = content.role == "model" ? "assistant" : "user"
            messages.append(OpenAIModels.ChatMessage(role: role, content: .text(text)))
        }

        return OpenAIModels.ChatCompletionRequest(
            model: model,
            messages: messages,
            maxTokens: request.generationConfig?.maxOutputTokens,
            temperature: request.generationConfig?.temperature,
            topP: request.generationConfig?.topP,
            stop: request.generationConfig?.stopSequences
        )
    }

    public static func openAIToGeminiResponse(_ response: OpenAIModels.ChatCompletionResponse) -> GeminiModels
        .GenerateContentResponse
    {
        let parts: [GeminiModels.Part]
        if let toolCalls = response.choices.first?.message.toolCalls, !toolCalls.isEmpty {
            parts = toolCalls.map { toolCall in
                GeminiModels.Part(functionCall: GeminiModels.FunctionCall(
                    name: toolCall.function.name,
                    args: toolCall.function.arguments
                ))
            }
        } else {
            let text: String = switch response.choices.first?.message.content {
            case let .text(t): t
            case let .parts(parts): parts.compactMap(\.text).joined(separator: "\n")
            case .none: ""
            }
            parts = [GeminiModels.Part(text: text)]
        }

        let finishReason: String = switch response.choices.first?.finishReason {
        case "stop": "STOP"
        case "length": "MAX_TOKENS"
        case nil: "STOP"
        case let .some(other): other.uppercased()
        }

        return GeminiModels.GenerateContentResponse(
            candidates: [GeminiModels.Candidate(
                content: GeminiModels.Content(role: "model", parts: parts),
                finishReason: finishReason
            )],
            usageMetadata: response.usage.map {
                GeminiModels.UsageMetadata(
                    promptTokenCount: $0.promptTokens,
                    candidatesTokenCount: $0.completionTokens,
                    totalTokenCount: $0.totalTokens
                )
            }
        )
    }
}
