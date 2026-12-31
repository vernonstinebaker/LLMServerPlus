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
        let service = modelService
        if request.includeReasoning == true {
            let state = NormalizedStreamState(
                id: "chatcmpl-\(UUID().uuidString.prefix(8))",
                created: Int64(Date().timeIntervalSince1970),
                model: request.model
            )
            return await Self.runStream(session: session, initialState: state) {
                try await service.streamNormalizedEvents(request: request, priority: priority)
            }
        }
        return await Self.runStream(session: session, initialState: DefaultStreamState()) {
            try await service.streamChat(request: request, priority: priority)
        }
    }

    private static func runStream<Accumulator: StreamAccumulator>(
        session: StreamSession,
        initialState: Accumulator,
        open: @escaping @Sendable () async throws -> AsyncThrowingStream<Accumulator.Item, Error>
    ) async -> StreamUsage {
        await raceWithDisconnect(session: session) {
            guard let stream = await openStream(session: session, open: open) else {
                return zeroUsage
            }
            return await drainStream(stream, session: session, initialState: initialState)
        }
    }

    private static func openStream<Item: Sendable>(
        session: StreamSession,
        open: @Sendable () async throws -> AsyncThrowingStream<Item, Error>
    ) async -> AsyncThrowingStream<Item, Error>? {
        do {
            return try await open()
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

    private static func drainStream<Accumulator: StreamAccumulator>(
        _ stream: AsyncThrowingStream<Accumulator.Item, Error>,
        session: StreamSession,
        initialState: Accumulator
    ) async -> StreamUsage {
        defer { session.keepAliveTask.cancel() }
        var state = initialState
        do {
            for try await item in stream {
                session.keepAliveTask.cancel()
                guard let json = try? JSONCoding.encodeString(state.nextChunk(for: item)) else { break }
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
            let result = await group.next() ?? zeroUsage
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

private protocol StreamAccumulator: Sendable {
    associatedtype Item: Sendable
    mutating func nextChunk(for item: Item) -> OpenAIModels.ChatCompletionChunk
    func usage(cancelled: Bool) -> OpenAIHandler.StreamUsage
}

private struct DefaultStreamState: StreamAccumulator {
    var promptTokens: Int?
    var completionTokens: Int?
    var outputTokens = 0
    var queueWaitMs: Double?
    var rejectedToolCalls: Int?
    var finishReason: String?

    mutating func nextChunk(for chunk: OpenAIModels.ChatCompletionChunk) -> OpenAIModels.ChatCompletionChunk {
        promptTokens = chunk.usage?.promptTokens ?? promptTokens
        completionTokens = chunk.usage?.completionTokens ?? completionTokens
        queueWaitMs = chunk.usage?.xQueueWaitMs ?? queueWaitMs
        rejectedToolCalls = chunk.usage?.xRejectedToolCalls ?? rejectedToolCalls
        if let reason = chunk.choices.first?.finishReason { finishReason = reason }
        outputTokens += chunk.choices.reduce(0) { $0 + ($1.delta.content?.isEmpty == false ? 1 : 0) }
        return chunk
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

private struct NormalizedStreamState: StreamAccumulator {
    let id: String
    let created: Int64
    let model: String
    var promptTokens: Int?
    var completionTokens: Int?
    var rejectedToolCalls = 0
    var finishReason: String?
    var toolCallIndex = 0

    mutating func nextChunk(for event: NormalizedStreamEvent) -> OpenAIModels.ChatCompletionChunk {
        let currentIndex = toolCallIndex
        switch event {
        case let .usage(prompt, completion, _, _):
            promptTokens = prompt
            completionTokens = completion
        case .toolInvocation:
            finishReason = "tool_calls"
            toolCallIndex += 1
        case let .finish(reason):
            finishReason = finishReason ?? reason ?? "stop"
        case .rejectedToolCall:
            rejectedToolCalls += 1
        case .content, .reasoning:
            break
        }
        return OpenAIHandler.normalizedEventToChunk(
            event,
            id: id,
            created: created,
            model: model,
            toolCallIndex: currentIndex
        )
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
