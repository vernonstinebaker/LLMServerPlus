import Foundation
import LLMServerModels

public enum GeminiFormatMapper {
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
        let text = response.candidates?.first?.content?.parts.compactMap(\.text).joined() ?? ""
        let finishReason = response.candidates?.first?.finishReason ?? "STOP"
        let openAIFinish = finishReason == "STOP" ? "stop" : "length"

        return OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-\(UUID().uuidString.prefix(8))",
            created: Int64(Date().timeIntervalSince1970),
            model: model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: OpenAIModels.ChatMessage(role: "assistant", content: .text(text)),
                finishReason: openAIFinish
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
