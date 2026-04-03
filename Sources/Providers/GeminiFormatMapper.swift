import Foundation
import LLMServerModels

public enum GeminiFormatMapper {

    public static func openAIToGeminiContents(_ request: OpenAIModels.ChatCompletionRequest) -> [GeminiModels.Content] {
        request.messages.map { msg in
            let parts: [GeminiModels.Part]
            switch msg.content {
            case .text(let t):
                parts = [GeminiModels.Part(text: t)]
            case .parts(let p):
                parts = p.map { GeminiModels.Part(text: $0.text ?? "") }
            case .none:
                parts = []
            }
            let role = msg.role == "assistant" ? "model" : "user"
            return GeminiModels.Content(role: role, parts: parts)
        }
    }

    public static func geminiResponseToOpenAI(_ response: GeminiModels.GenerateContentResponse, model: String) -> OpenAIModels.ChatCompletionResponse {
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

    public static func geminiRequestToOpenAI(_ request: GeminiModels.GenerateContentRequest, model: String) -> OpenAIModels.ChatCompletionRequest {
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

    public static func openAIToGeminiResponse(_ response: OpenAIModels.ChatCompletionResponse) -> GeminiModels.GenerateContentResponse {
        let text: String
        switch response.choices.first?.message.content {
        case .text(let t): text = t
        case .parts(let parts): text = parts.compactMap(\.text).joined(separator: "\n")
        case .none: text = ""
        }

        let finishReason: String = switch response.choices.first?.finishReason {
        case "stop": "STOP"
        case "length": "MAX_TOKENS"
        case nil: "STOP"
        case .some(let other): other.uppercased()
        }

        return GeminiModels.GenerateContentResponse(
            candidates: [GeminiModels.Candidate(
                content: GeminiModels.Content(role: "model", parts: [GeminiModels.Part(text: text)]),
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
