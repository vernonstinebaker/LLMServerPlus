import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1

extension OpenAIHandler {
    private struct StreamSession {
        let request: OpenAIModels.ChatCompletionRequest
        let priority: RequestPriority
        let writer: SSEStream.BufferedWriter
        let context: NIOLoopBound<ChannelHandlerContext>
        let eventLoop: EventLoop
        let keepAliveTask: Task<Void, Never>
        let bp: BackpressureHeaders
    }

    public func handleChatCompletionStream(
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)],
        forwardedSessionID: String? = nil
    ) async -> StreamUsage {
        guard let body, let decoded = try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return Self.zeroUsage
        }
        if let validationError = OpenAIChatRequestValidator.validate(decoded) {
            Self.writeBadRequest(validationError, context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            return Self.zeroUsage
        }
        let request = decoded.with(forwardedSessionID: forwardedSessionID)
        let bp = await modelService.backpressureHeaders()
        SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders + bp.headers)

        let writer = SSEStream.BufferedWriter(context: context, eventLoop: eventLoop)
        let keepAliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { break }
                writer.writeComment("keep-alive")
            }
        }
        let session = StreamSession(
            request: request,
            priority: priority,
            writer: writer,
            context: context,
            eventLoop: eventLoop,
            keepAliveTask: keepAliveTask,
            bp: bp
        )
        return request.includeReasoning == true
            ? await streamNormalized(session)
            : await streamDefault(session)
    }

    private func streamDefault(_ session: StreamSession) async -> StreamUsage {
        let service = modelService
        return await Self.raceWithDisconnect(session: session) {
            guard let stream = await Self.openDefaultStream(service: service, session: session) else {
                return Self.zeroUsage
            }
            return await Self.drainDefaultStream(stream, session: session)
        }
    }

    private static func openDefaultStream(
        service: any ModelService,
        session: StreamSession
    ) async -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>? {
        do {
            return try await service.streamChat(request: session.request, priority: session.priority)
        } catch is CancellationError {
            session.keepAliveTask.cancel()
            return nil
        } catch SchedulerError.queueFull {
            session.keepAliveTask.cancel()
            SSEStream.writeError(
                "Server queue is full. Retry after \(session.bp.retryAfterSeconds) seconds.",
                context: session.context,
                eventLoop: session.eventLoop
            )
            SSEStream.writeDone(context: session.context, eventLoop: session.eventLoop)
            return nil
        } catch {
            session.keepAliveTask.cancel()
            SSEStream.writeError(errorMessage(error), context: session.context, eventLoop: session.eventLoop)
            SSEStream.writeDone(context: session.context, eventLoop: session.eventLoop)
            return nil
        }
    }

    private static func drainDefaultStream(
        _ stream: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>,
        session: StreamSession
    ) async -> StreamUsage {
        defer { session.keepAliveTask.cancel() }
        var state = DefaultStreamState()
        do {
            for try await chunk in stream {
                session.keepAliveTask.cancel()
                state.record(chunk)
                guard let json = try? JSONCoding.encodeString(chunk) else { break }
                session.writer.writeChunk(json)
            }
            session.keepAliveTask.cancel()
            session.writer.writeDone()
        } catch is CancellationError {
            session.writer.flush()
            return state.usage(cancelled: true)
        } catch {
            session.keepAliveTask.cancel()
            session.writer.flush()
            Self.reportStreamError(model: session.request.model, error: error, session: session)
        }
        return state.usage(cancelled: Task.isCancelled)
    }

    private func streamNormalized(_ session: StreamSession) async -> StreamUsage {
        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)
        let service = modelService
        let toChunk: @Sendable (NormalizedStreamEvent, Int) -> OpenAIModels.ChatCompletionChunk = {
            Self.normalizedEventToChunk(
                $0,
                id: id,
                created: created,
                model: session.request.model,
                toolCallIndex: $1
            )
        }
        return await Self.raceWithDisconnect(session: session) {
            await Self.drainNormalizedStream(service: service, session: session, toChunk: toChunk)
        }
    }

    private static func raceWithDisconnect(
        session: StreamSession,
        work: @escaping @Sendable () async -> StreamUsage
    ) async -> StreamUsage {
        await withTaskGroup(of: StreamUsage.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await ChannelLiveness.awaitDisconnect(context: session.context, eventLoop: session.eventLoop)
                return StreamUsage(cancelled: true)
            }
            let result = await group.next() ?? Self.zeroUsage
            group.cancelAll()
            return result
        }
    }

    private static func writeBadRequest(
        _ message: String,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)]
    ) {
        let payload = #"{"error":{"message":"\#(SSEStream.jsonEscape(message))","type":"invalid_request_error"}}"#
        eventLoop.execute {
            let ctx = context.value
            guard ctx.channel.isActive else { return }
            var headers = HTTPHeaders(corsHeaders)
            headers.replaceOrAdd(name: "Content-Type", value: "application/json")
            headers.add(name: "Content-Length", value: String(payload.utf8.count))
            headers.replaceOrAdd(name: "Connection", value: "close")
            let head = HTTPResponseHead(version: .http1_1, status: .badRequest, headers: headers)
            var buffer = ctx.channel.allocator.buffer(capacity: payload.utf8.count)
            buffer.writeString(payload)
            ctx.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
            ctx.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
            ctx.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil as HTTPHeaders?)))
                .whenComplete { _ in context.value.close(promise: nil) }
        }
    }

    private static func drainNormalizedStream(
        service: any ModelService,
        session: StreamSession,
        toChunk: @Sendable (NormalizedStreamEvent, Int) -> OpenAIModels.ChatCompletionChunk
    ) async -> StreamUsage {
        defer { session.keepAliveTask.cancel() }
        let eventStream: AsyncThrowingStream<NormalizedStreamEvent, Error>
        do {
            eventStream = try await service.streamNormalizedEvents(request: session.request, priority: session.priority)
        } catch is CancellationError {
            return Self.zeroUsage
        } catch {
            SSEStream.writeError(errorMessage(error), context: session.context, eventLoop: session.eventLoop)
            SSEStream.writeDone(context: session.context, eventLoop: session.eventLoop)
            return Self.zeroUsage
        }

        var state = NormalizedStreamState()
        var toolCallIndex = 0
        do {
            for try await event in eventStream {
                session.keepAliveTask.cancel()
                state.record(event)
                let currentIndex = toolCallIndex
                if case .toolInvocation = event { toolCallIndex += 1 }
                guard let json = try? JSONCoding.encodeString(toChunk(event, currentIndex)) else { break }
                session.writer.writeChunk(json)
            }
            session.keepAliveTask.cancel()
            session.writer.writeDone()
        } catch is CancellationError {
            session.writer.flush()
            return state.usage(cancelled: true)
        } catch {
            session.keepAliveTask.cancel()
            session.writer.flush()
            reportStreamError(model: session.request.model, error: error, session: session)
        }
        return state.usage(cancelled: Task.isCancelled)
    }

    private static func reportStreamError(model: String, error: Error, session: StreamSession) {
        let message = errorMessage(error)
        FileHandle.standardError.write(Data(
            "[stream-error] path=/v1/chat/completions model=\(model) error=\(message)\n".utf8
        ))
        SSEStream.writeError(message, context: session.context, eventLoop: session.eventLoop)
        SSEStream.writeDone(context: session.context, eventLoop: session.eventLoop)
    }

    static func normalizedEventToChunk(
        _ event: NormalizedStreamEvent,
        id: String,
        created: Int64,
        model: String,
        toolCallIndex: Int = 0
    ) -> OpenAIModels.ChatCompletionChunk {
        switch event {
        case let .content(text):
            OpenAIModels.ChatCompletionChunk(
                id: id, created: created, model: model,
                choices: [.init(index: 0, delta: .init(content: text), finishReason: nil)]
            )
        case let .reasoning(text):
            OpenAIModels.ChatCompletionChunk(
                id: id, created: created, model: model,
                choices: [.init(index: 0, delta: .init(reasoningContent: text), finishReason: nil)]
            )
        case let .toolInvocation(name, argsJSON):
            OpenAIModels.ChatCompletionChunk(
                id: id, created: created, model: model,
                choices: [.init(
                    index: 0,
                    delta: .init(toolCalls: [.init(
                        index: toolCallIndex,
                        id: "call_\(id)_\(toolCallIndex)",
                        function: .init(name: name, arguments: argsJSON)
                    )]),
                    finishReason: "tool_calls"
                )]
            )
        case .rejectedToolCall:
            OpenAIModels.ChatCompletionChunk(
                id: id, created: created, model: model,
                choices: [.init(index: 0, delta: .init())]
            )
        case let .finish(reason):
            OpenAIModels.ChatCompletionChunk(
                id: id, created: created, model: model,
                choices: [.init(index: 0, delta: .init(), finishReason: reason ?? "stop")]
            )
        case let .usage(promptTokens, completionTokens, cachedTokens, loopDetected):
            OpenAIModels.ChatCompletionChunk(
                id: id, created: created, model: model,
                choices: [],
                usage: .init(
                    promptTokens: promptTokens,
                    completionTokens: completionTokens,
                    totalTokens: promptTokens + completionTokens,
                    xLoopDetected: loopDetected ? true : nil,
                    promptTokensDetails: cachedTokens > 0 ? .init(cachedTokens: cachedTokens) : nil
                )
            )
        }
    }
}

private struct DefaultStreamState {
    var promptTokens: Int?
    var completionTokens: Int?
    var outputTokens = 0
    var queueWaitMs: Double?
    var rejectedToolCalls: Int?
    var finishReason: String?

    mutating func record(_ chunk: OpenAIModels.ChatCompletionChunk) {
        promptTokens = chunk.usage?.promptTokens ?? promptTokens
        completionTokens = chunk.usage?.completionTokens ?? completionTokens
        queueWaitMs = chunk.usage?.xQueueWaitMs ?? queueWaitMs
        rejectedToolCalls = chunk.usage?.xRejectedToolCalls ?? rejectedToolCalls
        if let reason = chunk.choices.first?.finishReason { finishReason = reason }
        outputTokens += chunk.choices.reduce(0) { $0 + ($1.delta.content?.isEmpty == false ? 1 : 0) }
    }

    func usage(cancelled: Bool) -> OpenAIHandler.StreamUsage {
        OpenAIHandler.StreamUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens ?? outputTokens,
            queueWaitMs: queueWaitMs,
            cancelled: cancelled,
            rejectedToolCalls: rejectedToolCalls,
            finishReason: finishReason
        )
    }
}

private struct NormalizedStreamState {
    var promptTokens: Int?
    var completionTokens: Int?
    var rejectedToolCalls = 0
    var finishReason: String?

    mutating func record(_ event: NormalizedStreamEvent) {
        if case let .usage(prompt, completion, _, _) = event {
            promptTokens = prompt
            completionTokens = completion
        }
        if case .toolInvocation = event { finishReason = "tool_calls" }
        if case let .finish(reason) = event { finishReason = finishReason ?? reason ?? "stop" }
        if case .rejectedToolCall = event { rejectedToolCalls += 1 }
    }

    func usage(cancelled: Bool) -> OpenAIHandler.StreamUsage {
        OpenAIHandler.StreamUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            cancelled: cancelled,
            rejectedToolCalls: rejectedToolCalls > 0 ? rejectedToolCalls : nil,
            finishReason: finishReason
        )
    }
}
