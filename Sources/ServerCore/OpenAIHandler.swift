import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1

public struct OpenAIHandler {
    public struct StreamUsage: Sendable {
        public let promptTokens: Int?
        public let completionTokens: Int?
        public let queueWaitMs: Double?
        /// True when the client went away before the response finished.
        public let cancelled: Bool
        public let rejectedToolCalls: Int?

        public init(
            promptTokens: Int? = nil,
            completionTokens: Int? = nil,
            queueWaitMs: Double? = nil,
            cancelled: Bool = false,
            rejectedToolCalls: Int? = nil
        ) {
            self.promptTokens = promptTokens
            self.completionTokens = completionTokens
            self.queueWaitMs = queueWaitMs
            self.cancelled = cancelled
            self.rejectedToolCalls = rejectedToolCalls
        }
    }

    private static let zeroUsage = StreamUsage()

    /// 499: the client closed the connection before the response was finished.
    static let clientClosedStatus = ChannelLiveness.clientClosedStatus

    private let modelService: any ModelService
    private let localModelLister: @Sendable () async -> [ModelInfo]

    public init(
        modelService: any ModelService,
        localModelLister: (@Sendable () async -> [ModelInfo])? = nil
    ) {
        self.modelService = modelService
        self.localModelLister = localModelLister ?? { await modelService.listModels() }
    }

    public func handleModels() async -> String {
        let localModels = await localModelLister()
        let entries = localModels.map { model in
            OpenAIModels.ModelEntry(
                id: model.id,
                contextLength: model.contextLength,
                capabilities: model.capabilities
            )
        }
        let response = OpenAIModels.ModelsResponse(data: entries)
        guard let json = try? JSONCoding.encodeString(response) else {
            return errorJSON("Failed to encode models response")
        }
        return json
    }

    public func handleChatCompletionWithHeaders(
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>? = nil,
        eventLoop: EventLoop? = nil,
        forwardedSessionID: String? = nil
    ) async -> (status: HTTPResponseStatus, json: String, headers: [(String, String)]) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"), [])
        }

        guard let decoded = try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid request body"), [])
        }
        let request = decoded.with(forwardedSessionID: forwardedSessionID)

        let bp = await modelService.backpressureHeaders()

        let service = modelService
        do {
            let response = try await ChannelLiveness.completeWithLiveness(
                context: context,
                eventLoop: eventLoop
            ) {
                try await service.completeChat(request: request, priority: priority)
            }
            guard let json = try? JSONCoding.encodeString(response) else {
                return (.internalServerError, errorJSON("Failed to encode response"), bp.headers)
            }
            return (.ok, json, bp.headers)
        } catch is CancellationError {
            return (Self.clientClosedStatus, errorJSON("Client closed the request"), bp.headers)
        } catch SchedulerError.queueFull {
            return (
                .tooManyRequests,
                errorJSON("Server queue is full. Retry after \(bp.retryAfterSeconds) seconds."),
                bp.withRetryAfter
            )
        } catch let error as RemoteCapabilityError {
            return (.badRequest, errorJSON(errorMessage(error)), bp.headers)
        } catch let error as SchedulerError where error.admissionStatus != nil {
            return (
                error.admissionStatus ?? .internalServerError,
                errorJSON(error.admissionMessage ?? error.localizedDescription),
                bp.headers
            )
        } catch let error as MLXServiceError where error.isModelNotFound {
            return (.notFound, errorJSON(errorMessage(error)), bp.headers)
        } catch {
            return (.internalServerError, errorJSON(errorMessage(error)), bp.headers)
        }
    }

    public func handleEmbeddings(
        body: Data?,
        priority: RequestPriority = .normal
    ) async -> (status: HTTPResponseStatus, json: String, headers: [(String, String)]) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"), [])
        }

        guard let request = try? JSONCoding.decode(OpenAIModels.EmbeddingRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid request body"), [])
        }

        let bp = await modelService.backpressureHeaders()

        do {
            let response = try await modelService.createEmbeddings(request: request, priority: priority)
            guard let json = try? JSONCoding.encodeString(response) else {
                return (.internalServerError, errorJSON("Failed to encode response"), bp.headers)
            }
            return (.ok, json, bp.headers)
        } catch SchedulerError.queueFull {
            return (
                .tooManyRequests,
                errorJSON("Server queue is full. Retry after \(bp.retryAfterSeconds) seconds."),
                bp.withRetryAfter
            )
        } catch let error as RemoteCapabilityError {
            return (.badRequest, errorJSON(errorMessage(error)), bp.headers)
        } catch {
            return (.internalServerError, errorJSON(errorMessage(error)), bp.headers)
        }
    }

    public func handleChatCompletionStream(
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)],
        forwardedSessionID: String? = nil
    ) async -> StreamUsage {
        guard
            let body,
            let decoded = try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else
        {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return StreamUsage(promptTokens: nil, completionTokens: nil, queueWaitMs: nil)
        }
        let request = decoded.with(forwardedSessionID: forwardedSessionID)

        let bp = await modelService.backpressureHeaders()

        SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders + bp.headers)
        let writer = SSEStream.BufferedWriter(context: context, eventLoop: eventLoop)
        let isChannelActive = ChannelLiveness.liveness(context: context, eventLoop: eventLoop)

        let keepAliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { break }
                writer.writeComment("keep-alive")
            }
        }

        if request.includeReasoning == true {
            return await streamNormalized(
                request: request,
                priority: priority,
                writer: writer,
                context: context,
                eventLoop: eventLoop,
                keepAliveTask: keepAliveTask,
                isChannelActive: isChannelActive
            )
        } else {
            return await streamDefault(
                request: request,
                priority: priority,
                writer: writer,
                context: context,
                eventLoop: eventLoop,
                keepAliveTask: keepAliveTask,
                isChannelActive: isChannelActive,
                bp: bp
            )
        }
    }

    private func streamDefault(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority,
        writer: SSEStream.BufferedWriter,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        keepAliveTask: Task<Void, Never>,
        isChannelActive: @escaping @Sendable () async -> Bool,
        bp: BackpressureHeaders
    ) async -> StreamUsage {
        let service = modelService

        return await withTaskGroup(of: StreamUsage.self) { group in
            group.addTask {
                guard
                    let stream = await Self.makeStream(
                        service: service,
                        request: request,
                        priority: priority,
                        keepAliveTask: keepAliveTask,
                        bp: bp,
                        context: context,
                        eventLoop: eventLoop
                    ) else { return Self.zeroUsage }
                return await Self.drainDefaultStream(
                    stream,
                    model: request.model,
                    writer: writer,
                    keepAliveTask: keepAliveTask,
                    context: context,
                    eventLoop: eventLoop
                )
            }
            group.addTask {
                try? await ChannelLiveness.awaitDisconnect(isChannelActive: isChannelActive)
                return StreamUsage(cancelled: true)
            }
            let result = await group.next() ?? Self.zeroUsage
            group.cancelAll()
            return result
        }
    }

    private static func drainDefaultStream(
        _ stream: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>,
        model: String,
        writer: SSEStream.BufferedWriter,
        keepAliveTask: Task<Void, Never>,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop
    ) async -> StreamUsage {
        defer { keepAliveTask.cancel() }
        var promptTokens: Int?
        var completionTokens: Int?
        var outputTokens = 0
        var queueWaitMs: Double?
        var rejectedToolCalls: Int?
        do {
            for try await chunk in stream {
                keepAliveTask.cancel()
                let delta = trackStreamChunk(chunk)
                promptTokens = delta.promptTokens ?? promptTokens
                completionTokens = delta.completionTokens ?? completionTokens
                queueWaitMs = delta.queueWaitMs ?? queueWaitMs
                rejectedToolCalls = delta.rejectedToolCalls ?? rejectedToolCalls
                outputTokens += delta.outputDelta
                guard let json = try? JSONCoding.encodeString(chunk) else { break }
                writer.writeChunk(json)
            }
            keepAliveTask.cancel()
            writer.writeDone()
        } catch is CancellationError {
            writer.flush()
            return StreamUsage(
                promptTokens: promptTokens,
                completionTokens: completionTokens ?? outputTokens,
                queueWaitMs: queueWaitMs,
                cancelled: true,
                rejectedToolCalls: rejectedToolCalls
            )
        } catch {
            keepAliveTask.cancel()
            writer.flush()
            // Mid-generation stream failures were previously invisible: the
            // error went to the SSE wire only, so production logs showed
            // status-200 rows with no finish reason and no way to diagnose
            // the failure (e.g. wired-limit exhaustion on big-model
            // rotations). Record it server-side.
            FileHandle.standardError.write(Data(
                "[stream-error] path=/v1/chat/completions model=\(model) error=\(errorMessage(error))\n"
                    .utf8
            ))
            SSEStream.writeError(errorMessage(error), context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
        }
        return StreamUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens ?? outputTokens,
            queueWaitMs: queueWaitMs,
            cancelled: Task.isCancelled,
            rejectedToolCalls: rejectedToolCalls
        )
    }

    private static func makeStream(
        service: any ModelService,
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority,
        keepAliveTask: Task<Void, Never>,
        bp: BackpressureHeaders,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop
    ) async -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>? {
        do {
            return try await service.streamChat(request: request, priority: priority)
        } catch is CancellationError {
            keepAliveTask.cancel()
            return nil
        } catch SchedulerError.queueFull {
            keepAliveTask.cancel()
            SSEStream.writeError(
                "Server queue is full. Retry after \(bp.retryAfterSeconds) seconds.",
                context: context, eventLoop: eventLoop
            )
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return nil
        } catch {
            keepAliveTask.cancel()
            SSEStream.writeError(errorMessage(error), context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return nil
        }
    }

    private struct StreamChunkDelta {
        let promptTokens: Int?
        let completionTokens: Int?
        let outputDelta: Int
        let queueWaitMs: Double?
        let rejectedToolCalls: Int?
    }

    private static func trackStreamChunk(_ chunk: OpenAIModels.ChatCompletionChunk) -> StreamChunkDelta {
        let promptTokens = chunk.usage?.promptTokens
        let completionTokens = chunk.usage?.completionTokens
        let queueWaitMs = chunk.usage?.xQueueWaitMs
        let rejectedToolCalls = chunk.usage?.xRejectedToolCalls
        let outputDelta = chunk.choices.reduce(0) { sum, choice in
            sum + (choice.delta.content?.isEmpty == false ? 1 : 0)
        }
        return StreamChunkDelta(
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            outputDelta: outputDelta,
            queueWaitMs: queueWaitMs,
            rejectedToolCalls: rejectedToolCalls
        )
    }

    private func streamNormalized(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority,
        writer: SSEStream.BufferedWriter,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        keepAliveTask: Task<Void, Never>,
        isChannelActive: @escaping @Sendable () async -> Bool
    ) async -> StreamUsage {
        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)
        let model = request.model
        let service = modelService

        return await withTaskGroup(of: StreamUsage.self) { group in
            let toChunk: @Sendable (NormalizedStreamEvent) -> OpenAIModels.ChatCompletionChunk = {
                Self.normalizedEventToChunk($0, id: id, created: created, model: model)
            }
            group.addTask {
                defer { keepAliveTask.cancel() }
                let eventStream: AsyncThrowingStream<NormalizedStreamEvent, Error>
                do {
                    eventStream = try await service.streamNormalizedEvents(request: request, priority: priority)
                } catch is CancellationError {
                    return Self.zeroUsage
                } catch {
                    SSEStream.writeError(errorMessage(error), context: context, eventLoop: eventLoop)
                    SSEStream.writeDone(context: context, eventLoop: eventLoop)
                    return Self.zeroUsage
                }
                var promptTokens: Int?
                var completionTokens: Int?
                var rejectedToolCalls = 0
                do {
                    for try await event in eventStream {
                        keepAliveTask.cancel()
                        if case let .usage(p, c, _, _) = event {
                            promptTokens = p
                            completionTokens = c
                        }
                        if case .rejectedToolCall = event {
                            rejectedToolCalls += 1
                        }
                        let chunk = toChunk(event)
                        guard let json = try? JSONCoding.encodeString(chunk) else { break }
                        writer.writeChunk(json)
                    }
                    keepAliveTask.cancel()
                    writer.writeDone()
                } catch is CancellationError {
                    writer.flush()
                    return StreamUsage(
                        promptTokens: promptTokens,
                        completionTokens: completionTokens,
                        cancelled: true,
                        rejectedToolCalls: rejectedToolCalls > 0 ? rejectedToolCalls : nil
                    )
                } catch {
                    keepAliveTask.cancel()
                    writer.flush()
                    // Mirror the default-drain logging: mid-generation
                    // failures must be diagnosable from server.log.
                    FileHandle.standardError.write(Data(
                        "[stream-error] path=/v1/chat/completions model=\(model) error=\(errorMessage(error))\n"
                            .utf8
                    ))
                    SSEStream.writeError(errorMessage(error), context: context, eventLoop: eventLoop)
                    SSEStream.writeDone(context: context, eventLoop: eventLoop)
                }
                return StreamUsage(
                    promptTokens: promptTokens,
                    completionTokens: completionTokens,
                    cancelled: Task.isCancelled,
                    rejectedToolCalls: rejectedToolCalls > 0 ? rejectedToolCalls : nil
                )
            }
            group.addTask {
                try? await ChannelLiveness.awaitDisconnect(isChannelActive: isChannelActive)
                return StreamUsage(cancelled: true)
            }
            let result = await group.next() ?? StreamUsage(promptTokens: nil, completionTokens: nil, queueWaitMs: nil)
            group.cancelAll()
            return result
        }
    }

    private static func normalizedEventToChunk(
        _ event: NormalizedStreamEvent,
        id: String,
        created: Int64,
        model: String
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
                        id: "call_\(id)",
                        function: .init(name: name, arguments: argsJSON)
                    )]),
                    finishReason: "tool_calls"
                )]
            )
        case .rejectedToolCall:
            // Counted by the caller; never surfaced as content.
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
                    promptTokensDetails: cachedTokens > 0
                        ? .init(cachedTokens: cachedTokens)
                        : nil
                )
            )
        }
    }

    public func handleQueueStatus() async -> String {
        let snapshot = await modelService.queueStatusSnapshot()
        return #"{"queue_depth":\#(snapshot.queueDepth),"queue_capacity":\#(snapshot.queueCapacity),"active_slots":\#(snapshot.activeSlots),"slot_capacity":\#(snapshot.slotCapacity)}"#
    }

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"error":{"message":"\#(escaped)","type":"invalid_request_error"}}"#
    }
}
