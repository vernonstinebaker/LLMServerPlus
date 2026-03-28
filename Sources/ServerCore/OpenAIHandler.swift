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
        return (try? JSONCoding.encodeString(response)) ?? "{}"
    }

    public func handleChatCompletion(body: Data?) async -> (status: HTTPResponseStatus, json: String) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"))
        }

        guard let request = try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid request body"))
        }

        do {
            let response = try await modelService.completeChat(request: request)
            return (.ok, try JSONCoding.encodeString(response))
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription))
        }
    }

    public func handleChatCompletionStream(body: Data?, context: NIOLoopBound<ChannelHandlerContext>, eventLoop: EventLoop, corsHeaders: [(String, String)]) async {
        guard let body,
              let request = try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return
        }

        SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
        let writer = SSEStream.BufferedWriter(context: context, eventLoop: eventLoop)

        do {
            let stream = try await modelService.streamChat(request: request)
            for try await chunk in stream {
                if let json = try? JSONCoding.encodeString(chunk) {
                    writer.writeChunk(json)
                }
            }
            writer.writeDone()
        } catch {
            writer.flush()
            SSEStream.writeError(error.localizedDescription, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
        }
    }

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"error":{"message":"\#(escaped)","type":"invalid_request_error"}}"#
    }
}
