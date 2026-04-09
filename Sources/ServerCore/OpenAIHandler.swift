import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1

public struct OpenAIHandler {
    public struct StreamUsage: Sendable {
        public let promptTokens: Int?
        public let completionTokens: Int?
        public let toolsExecuted: [String]
    }

    private let modelService: any ModelService
    private let config: ServerConfig
    private let mcpService: any MCPService

    public init(modelService: any ModelService, config: ServerConfig, mcpService: any MCPService) {
        self.modelService = modelService
        self.config = config
        self.mcpService = mcpService
    }

    public func handleModels() async -> String {
        let localModels = await modelService.listModels()
        let entries = localModels.map { model in
            OpenAIModels.ModelEntry(id: model.id)
        }
        let response = OpenAIModels.ModelsResponse(data: entries)
        return (try? JSONCoding.encodeString(response)) ?? "{}"
    }

    public func handleChatCompletionWithHeaders(
        body: Data?,
        priority: RequestPriority = .normal
    ) async -> (status: HTTPResponseStatus, json: String, headers: [(
        String,
        String
    )], toolsExecuted: [String]) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"), [], [])
        }

        guard let request = try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid request body"), [], [])
        }

        let queueDepth = await modelService.queueDepth()
        let activeSlots = await modelService.activeSlotCount()
        let queueCapacity = await modelService.queueCapacity()
        let slotCapacity = await modelService.slotCapacity()
        let backpressureHeaders: [(String, String)] = [
            ("X-Queue-Depth", "\(queueDepth)"),
            ("X-Active-Slots", "\(activeSlots)"),
            ("X-Queue-Max", "\(queueCapacity)"),
            ("X-Max-Slots", "\(slotCapacity)")
        ]

        do {
            let response: OpenAIModels.ChatCompletionResponse
            var toolsExecuted: [String] = []
            if config.mcpAutoExecute {
                let loop = ToolExecutionLoop(modelService: modelService, mcpService: mcpService)
                let result = try await loop.run(request: request, priority: priority)
                response = result.response
                toolsExecuted = result.toolsExecuted
            } else {
                response = try await modelService.completeChat(request: request, priority: priority)
            }
            let json = (try? JSONCoding.encodeString(response)) ?? "{}"
            return (.ok, json, backpressureHeaders, toolsExecuted)
        } catch SchedulerError.queueFull {
            let retryAfterSeconds = max(1, queueDepth / max(activeSlots, 1))
            let headers = backpressureHeaders + [("Retry-After", "\(retryAfterSeconds)")]
            return (
                .tooManyRequests,
                errorJSON("Server queue is full. Retry after \(retryAfterSeconds) seconds."),
                headers,
                []
            )
        } catch {
            return (.internalServerError, errorJSON(String(describing: error)), backpressureHeaders, [])
        }
    }

    public func handleChatCompletionStream(
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        corsHeaders: [(String, String)]
    ) async -> StreamUsage {
        guard
            let body,
            let request = try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else
        {
            SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders)
            SSEStream.writeError("Invalid request body", context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return StreamUsage(promptTokens: nil, completionTokens: nil, toolsExecuted: [])
        }

        let queueDepth = await modelService.queueDepth()
        let activeSlots = await modelService.activeSlotCount()
        let queueCapacity = await modelService.queueCapacity()
        let slotCapacity = await modelService.slotCapacity()
        let backpressureHeaders: [(String, String)] = [
            ("X-Queue-Depth", "\(queueDepth)"),
            ("X-Active-Slots", "\(activeSlots)"),
            ("X-Queue-Max", "\(queueCapacity)"),
            ("X-Max-Slots", "\(slotCapacity)")
        ]

        SSEStream.writeHeaders(context: context, eventLoop: eventLoop, corsHeaders: corsHeaders + backpressureHeaders)
        let writer = SSEStream.BufferedWriter(context: context, eventLoop: eventLoop)
        let isChannelActive: @Sendable () async -> Bool = {
            await (try? eventLoop.submit { context.value.channel.isActive }.get()) ?? false
        }

        let keepAliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { break }
                writer.writeComment("keep-alive")
            }
        }

        if config.mcpAutoExecute {
            return await streamWithLoop(
                request: request,
                priority: priority,
                writer: writer,
                context: context,
                eventLoop: eventLoop,
                keepAliveTask: keepAliveTask,
                isChannelActive: isChannelActive
            )
        } else if request.includeReasoning == true {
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
                queueDepth: queueDepth,
                activeSlots: activeSlots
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
        queueDepth: Int,
        activeSlots: Int
    ) async -> StreamUsage {
        let stream: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
        do {
            stream = try await modelService.streamChat(request: request, priority: priority)
        } catch SchedulerError.queueFull {
            keepAliveTask.cancel()
            let retryAfterSeconds = max(1, queueDepth / max(activeSlots, 1))
            SSEStream.writeError(
                "Server queue is full. Retry after \(retryAfterSeconds) seconds.",
                context: context,
                eventLoop: eventLoop
            )
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return StreamUsage(promptTokens: nil, completionTokens: nil, toolsExecuted: [])
        } catch {
            keepAliveTask.cancel()
            SSEStream.writeError(String(describing: error), context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return StreamUsage(promptTokens: nil, completionTokens: nil, toolsExecuted: [])
        }

        return await withTaskGroup(of: StreamUsage.self) { group in
            group.addTask {
                var promptTokens: Int?
                var completionTokens: Int?
                do {
                    for try await chunk in stream {
                        keepAliveTask.cancel()
                        if let u = chunk.usage {
                            promptTokens = u.promptTokens
                            completionTokens = u.completionTokens
                        }
                        guard let json = try? JSONCoding.encodeString(chunk) else { break }
                        writer.writeChunk(json)
                    }
                    keepAliveTask.cancel()
                    writer.writeDone()
                } catch is CancellationError {
                    writer.flush()
                } catch {
                    keepAliveTask.cancel()
                    writer.flush()
                    SSEStream.writeError(String(describing: error), context: context, eventLoop: eventLoop)
                    SSEStream.writeDone(context: context, eventLoop: eventLoop)
                }
                return StreamUsage(promptTokens: promptTokens, completionTokens: completionTokens, toolsExecuted: [])
            }
            group.addTask {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    guard !Task.isCancelled else { break }
                    if await !isChannelActive() { break }
                }
                return StreamUsage(promptTokens: nil, completionTokens: nil, toolsExecuted: [])
            }
            let result = await group.next() ?? StreamUsage(promptTokens: nil, completionTokens: nil, toolsExecuted: [])
            group.cancelAll()
            return result
        }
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
        let eventStream: AsyncThrowingStream<NormalizedStreamEvent, Error>
        do {
            eventStream = try await modelService.streamNormalizedEvents(request: request, priority: priority)
        } catch {
            keepAliveTask.cancel()
            SSEStream.writeError(String(describing: error), context: context, eventLoop: eventLoop)
            SSEStream.writeDone(context: context, eventLoop: eventLoop)
            return StreamUsage(promptTokens: nil, completionTokens: nil, toolsExecuted: [])
        }

        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)
        let model = request.model

        return await withTaskGroup(of: StreamUsage.self) { group in
            let toChunk: @Sendable (NormalizedStreamEvent) -> OpenAIModels.ChatCompletionChunk = {
                Self.normalizedEventToChunk($0, id: id, created: created, model: model)
            }
            group.addTask {
                var promptTokens: Int?
                var completionTokens: Int?
                do {
                    for try await event in eventStream {
                        keepAliveTask.cancel()
                        if case let .usage(p, c, _) = event {
                            promptTokens = p
                            completionTokens = c
                            continue
                        }
                        let chunk = toChunk(event)
                        guard let json = try? JSONCoding.encodeString(chunk) else { break }
                        writer.writeChunk(json)
                    }
                    keepAliveTask.cancel()
                    writer.writeDone()
                } catch is CancellationError {
                    writer.flush()
                } catch {
                    keepAliveTask.cancel()
                    writer.flush()
                    SSEStream.writeError(String(describing: error), context: context, eventLoop: eventLoop)
                    SSEStream.writeDone(context: context, eventLoop: eventLoop)
                }
                return StreamUsage(promptTokens: promptTokens, completionTokens: completionTokens, toolsExecuted: [])
            }
            group.addTask {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    guard !Task.isCancelled else { break }
                    if await !isChannelActive() { break }
                }
                return StreamUsage(promptTokens: nil, completionTokens: nil, toolsExecuted: [])
            }
            let result = await group.next() ?? StreamUsage(promptTokens: nil, completionTokens: nil, toolsExecuted: [])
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
        case let .finish(reason):
            OpenAIModels.ChatCompletionChunk(
                id: id, created: created, model: model,
                choices: [.init(index: 0, delta: .init(), finishReason: reason ?? "stop")]
            )
        case .usage:
            OpenAIModels.ChatCompletionChunk(
                id: id, created: created, model: model,
                choices: []
            )
        }
    }

    public func handleQueueStatus() async -> String {
        let queueDepth = await modelService.queueDepth()
        let queueCapacity = await modelService.queueCapacity()
        let activeSlots = await modelService.activeSlotCount()
        let slotCapacity = await modelService.slotCapacity()
        return #"{"queue_depth":\#(queueDepth),"queue_capacity":\#(queueCapacity),"active_slots":\#(activeSlots),"slot_capacity":\#(slotCapacity)}"#
    }

    private func streamWithLoop(
        request: OpenAIModels.ChatCompletionRequest,
        priority: RequestPriority,
        writer: SSEStream.BufferedWriter,
        context: NIOLoopBound<ChannelHandlerContext>,
        eventLoop: EventLoop,
        keepAliveTask: Task<Void, Never>,
        isChannelActive: @escaping @Sendable () async -> Bool
    ) async -> StreamUsage {
        let loop = ToolExecutionLoop(modelService: modelService, mcpService: mcpService)
        let loopStream = loop.stream(request: request, priority: priority)
        let id = "loop-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)
        let model = request.model

        var promptTokens: Int?
        var completionTokens: Int?
        var executedTools: [String] = []

        do {
            for try await event in loopStream {
                keepAliveTask.cancel()
                switch event {
                case let .trace(text):
                    let traceChunk = OpenAIModels.ChatCompletionChunk(
                        id: id,
                        created: created,
                        model: model,
                        choices: [.init(index: 0, delta: .init(content: text), finishReason: nil)]
                    )
                    if let json = try? JSONCoding.encodeString(traceChunk) {
                        writer.writeChunk(json)
                    }
                case let .chunk(chunk):
                    if let json = try? JSONCoding.encodeString(chunk) {
                        writer.writeChunk(json)
                    }
                case let .finalTokens(p, c):
                    promptTokens = p
                    completionTokens = c
                case .finalResponse:
                    break
                case let .toolCalled(name):
                    executedTools.append(name)
                }
            }
        } catch {
            keepAliveTask.cancel()
            SSEStream.writeError(String(describing: error), context: context, eventLoop: eventLoop)
        }

        keepAliveTask.cancel()
        writer.writeDone()
        return StreamUsage(promptTokens: promptTokens, completionTokens: completionTokens, toolsExecuted: executedTools)
    }

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"error":{"message":"\#(escaped)","type":"invalid_request_error"}}"#
    }
}
