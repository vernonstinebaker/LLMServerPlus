import Foundation
import Inference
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

    public func handleChatCompletionWithHeaders(body: Data?, priority: RequestPriority = .normal) async -> (status: HTTPResponseStatus, json: String, headers: [(String, String)]) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"), [])
        }

        guard let request = try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid request body"), [])
        }

        let queueDepth = await modelService.queueDepth()
        let activeSlots = await modelService.activeSlotCount()
        let backpressureHeaders: [(String, String)] = [
            ("X-Queue-Depth", "\(queueDepth)"),
            ("X-Active-Slots", "\(activeSlots)")
        ]

        do {
            let response = try await modelService.completeChat(request: request, priority: priority)
            let json = (try? JSONCoding.encodeString(response)) ?? "{}"
            return (.ok, json, backpressureHeaders)
        } catch SchedulerError.queueFull {
            let retryAfterSeconds = max(1, queueDepth / max(activeSlots, 1))
            let headers = backpressureHeaders + [("Retry-After", "\(retryAfterSeconds)")]
            return (.tooManyRequests, errorJSON("Server queue is full. Retry after \(retryAfterSeconds) seconds."), headers)
        } catch {
            return (.internalServerError, errorJSON(error.localizedDescription), backpressureHeaders)
        }
    }

    public func handleChatCompletionStream(body: Data?, priority: RequestPriority = .normal, context: NIOLoopBound<ChannelHandlerContext>, eventLoop: EventLoop, corsHeaders: [(String, String)]) async {
        guard let body,
              let request = try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return
        }

        let queueDepth = await modelService.queueDepth()
        let activeSlots = await modelService.activeSlotCount()
        let backpressureHeaders: [(String, String)] = [
            ("X-Queue-Depth", "\(queueDepth)"),
            ("X-Active-Slots", "\(activeSlots)")
        ]

        SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders + backpressureHeaders)
        let writer = SSEStream.BufferedWriter(context: context, eventLoop: eventLoop)
        let isChannelActive: @Sendable () async -> Bool = {
            (try? await eventLoop.submit { context.value.channel.isActive }.get()) ?? false
        }

        let keepAliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { break }
                writer.writeComment("keep-alive")
            }
        }

        let stream: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
        do {
            stream = try await modelService.streamChat(request: request, priority: priority)
        } catch SchedulerError.queueFull {
            keepAliveTask.cancel()
            let retryAfterSeconds = max(1, queueDepth / max(activeSlots, 1))
            SSEStream.writeError("Server queue is full. Retry after \(retryAfterSeconds) seconds.", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return
        } catch {
            keepAliveTask.cancel()
            SSEStream.writeError(error.localizedDescription, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return
        }

        do {
            for try await chunk in stream {
                keepAliveTask.cancel()
                guard await isChannelActive() else { break }
                if let json = try? JSONCoding.encodeString(chunk) {
                    writer.writeChunk(json)
                }
            }
            keepAliveTask.cancel()
            writer.writeDone()
        } catch {
            keepAliveTask.cancel()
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
