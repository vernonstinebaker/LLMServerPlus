import Foundation
import LLMServerModels
import NIOCore
import NIOHTTP1

public struct GeminiHandler {
    private let modelService: any ModelService

    public init(modelService: any ModelService) {
        self.modelService = modelService
    }

    public func handleGenerateContent(model: String, body: Data?) async -> (status: HTTPResponseStatus, json: String) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"))
        }

        guard let request = try? JSONCoding.decode(GeminiModels.GenerateContentRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid Gemini request body"))
        }

        let openAIRequest = geminiToOpenAI(request, model: model)

        do {
            let response = try await modelService.completeChat(request: openAIRequest)
            let geminiResponse = openAIToGemini(response)
            return (.ok, try JSONCoding.encodeString(geminiResponse))
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    public func handleStreamGenerateContent(model: String, body: Data?, context: NIOLoopBound<ChannelHandlerContext>, eventLoop: EventLoop, corsHeaders: [(String, String)]) async {
        guard let body,
              let request = try? JSONCoding.decode(GeminiModels.GenerateContentRequest.self, from: body) else {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return
        }

        let openAIRequest = geminiToOpenAI(request, model: model)
        SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)

        do {
            let stream = try await modelService.streamChat(request: openAIRequest)

            for try await chunk in stream {
                for choice in chunk.choices {
                    if let content = choice.delta.content, !content.isEmpty {
                        let streamChunk = GeminiModels.StreamChunk(
                            candidates: [GeminiModels.Candidate(
                                content: GeminiModels.Content(role: "model", parts: [GeminiModels.Part(text: content)]),
                                finishReason: nil
                            )]
                        )
                        SSEStream.writeChunk(streamChunk, context: context, eventLoop: eventLoop)
                    }
                    if choice.finishReason != nil {
                        let finalChunk = GeminiModels.StreamChunk(
                            candidates: [GeminiModels.Candidate(
                                content: GeminiModels.Content(role: "model", parts: []),
                                finishReason: "STOP"
                            )]
                        )
                        SSEStream.writeChunk(finalChunk, context: context, eventLoop: eventLoop)
                        SSEStream.writeDone(context: context, eventLoop: eventLoop)
                        return
                    }
                }
            }

            let finalChunk = GeminiModels.StreamChunk(
                candidates: [GeminiModels.Candidate(
                    content: GeminiModels.Content(role: "model", parts: []),
                    finishReason: "STOP"
                )]
            )
            SSEStream.writeChunk(finalChunk, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
        } catch {
            SSEStream.writeError(error.localizedDescription, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
        }
    }

    // MARK: - Format Conversion

    private func geminiToOpenAI(_ request: GeminiModels.GenerateContentRequest, model: String) -> OpenAIModels.ChatCompletionRequest {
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

    private func openAIToGemini(_ response: OpenAIModels.ChatCompletionResponse) -> GeminiModels.GenerateContentResponse {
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

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"error":{"code":400,"message":"\#(escaped)","status":"INVALID_ARGUMENT"}}"#
    }
}
