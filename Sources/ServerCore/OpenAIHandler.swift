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
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(response) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    public func handleChatCompletion(body: Data?) async -> (status: HTTPResponseStatus, json: String) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"))
        }

        let decoder = JSONDecoder()
        guard let request = try? decoder.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid request body"))
        }

        do {
            if request.stream == true {
                return (.ok, "") // streaming handled by caller
            }
            let response = try await modelService.completeChat(request: request)
            let encoder = JSONEncoder()
            let data = try encoder.encode(response)
            return (.ok, String(data: data, encoding: .utf8) ?? "{}")
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    public func handleChatCompletionStream(body: Data?, context: ChannelHandlerContext, corsHeaders: [(String, String)]) async {
        let decoder = JSONDecoder()
        guard let body,
              let request = try? decoder.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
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
        #"{"error":{"message":"\#(message)","type":"invalid_request_error"}}"#
    }
}
