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

    public func handleChatCompletion(body: Data?, priority: RequestPriority = .normal) async -> (status: HTTPResponseStatus, json: String) {
        let (status, json, _) = await handleChatCompletionWithHeaders(body: body, priority: priority)
        return (status, json)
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

        let stream: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
        do {
            stream = try await modelService.streamChat(request: request, priority: priority)
        } catch SchedulerError.queueFull {
            let retryAfterSeconds = max(1, queueDepth / max(activeSlots, 1))
            let headers429: [(String, String)] = backpressureHeaders + [
                ("Retry-After", "\(retryAfterSeconds)"),
                ("Content-Type", "application/json")
            ]
            writeNonStreamResponse(context: context, eventLoop: eventLoop, status: .tooManyRequests, extraHeaders: corsHeaders + headers429, body: errorJSON("Server queue is full. Retry after \(retryAfterSeconds) seconds."))
            return
        } catch {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders + backpressureHeaders)
            SSEStream.writeError(error.localizedDescription, context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return
        }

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

    public func handleChatCompletionStreamTestable(
        body: Data?,
        priority: RequestPriority = .normal,
        isChannelActive: @Sendable () async -> Bool,
        emitBody: (@Sendable (ByteBuffer) -> Void)?
    ) async {
        guard let body,
              let request = try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
            return
        }

        let stream: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
        do {
            stream = try await modelService.streamChat(request: request, priority: priority)
        } catch {
            return
        }

        let writer = SSEStream.BufferedWriter(emitBody: emitBody)

        do {
            for try await chunk in stream {
                guard await isChannelActive() else { break }
                if let json = try? JSONCoding.encodeString(chunk) {
                    writer.writeChunk(json)
                }
            }
            writer.writeDone()
        } catch {
            writer.flush()
        }
    }

    private func writeNonStreamResponse(context: NIOLoopBound<ChannelHandlerContext>, eventLoop: EventLoop, status: HTTPResponseStatus, extraHeaders: [(String, String)], body: String) {
        eventLoop.execute {
            let ctx = context.value
            guard ctx.channel.isActive else { return }
            var head = HTTPResponseHead(version: .http1_1, status: status)
            var headers = HTTPHeaders()
            for (name, value) in extraHeaders { headers.add(name: name, value: value) }
            headers.add(name: "Content-Length", value: "\(body.utf8.count)")
            headers.add(name: "Connection", value: "close")
            head.headers = headers
            var buffer = ctx.channel.allocator.buffer(capacity: body.utf8.count)
            buffer.writeString(body)
            ctx.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
            ctx.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
            ctx.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil as HTTPHeaders?)), promise: nil)
        }
    }

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"error":{"message":"\#(escaped)","type":"invalid_request_error"}}"#
    }
}
