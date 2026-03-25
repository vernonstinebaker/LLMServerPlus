import Foundation
import LLMServerModels
import NIOCore
import NIOHTTP1

public struct OpenAIHandler {
    private let modelService: any ModelService

    public init(modelService: any ModelService) {
        self.modelService = modelService
    }

    public func handleModels() async -> String {
        let localModels = await modelService.listModels()
        let entries = localModels.map { model in
            OpenAIModels.ModelEntry(id: model.id)
        }
        let response = OpenAIModels.ModelsResponse(data: entries)
        guard let data = try? JSONEncoder().encode(response) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    public func handleChatCompletion(body: Data?) async -> (status: HTTPResponseStatus, json: String) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"))
        }

        guard let request = try? JSONDecoder().decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid request body"))
        }

        if request.stream == true {
            return (.badRequest, errorJSON("Streaming requests should use Accept: text/event-stream"))
        }

        do {
            let response = try await modelService.completeChat(request: request)
            let data = try JSONEncoder().encode(response)
            return (.ok, String(data: data, encoding: .utf8) ?? "{}")
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    public func handleChatCompletionStream(body: Data?, context: ChannelHandlerContext, corsHeaders: [(String, String)]) async {
        guard let body,
              let request = try? JSONDecoder().decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
            SSEStream.writeHeaders(context: context, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context)
            SSEStream.writeDone(context: context)
            return
        }

        SSEStream.writeHeaders(context: context, corsHeaders: corsHeaders)

        do {
            let stream = try await modelService.streamChat(request: request)
            for try await chunk in stream {
                SSEStream.writeChunk(chunk, context: context)
            }
            SSEStream.writeDone(context: context)
        } catch {
            SSEStream.writeError(error.localizedDescription, context: context)
            SSEStream.writeDone(context: context)
        }
    }

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"error":{"message":"\#(escaped)","type":"invalid_request_error"}}"#
    }
}
