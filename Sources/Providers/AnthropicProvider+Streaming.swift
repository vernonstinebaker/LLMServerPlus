import Foundation
import LLMServerModels

extension AnthropicProvider {
    private func streamLineResponse(
        for request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<Data, Error> {
        guard let messagesURL = URL(string: "\(baseURL)/messages") else {
            throw ProviderError.requestFailed("invalid messages URL: \(baseURL)/messages")
        }
        var httpRequest = URLRequest(url: messagesURL)
        httpRequest.httpMethod = "POST"
        makeMessagesHTTPHeaders(&httpRequest, for: request)
        httpRequest.httpBody = try JSONCoding.encode(AnthropicFormatMapper.openAIRequestToAnthropic(
            request,
            stream: true
        ))

        let (lineStream, response) = try await chatTransport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("Anthropic stream failed (HTTP \(code))")
        }
        return lineStream
    }

    public func streamChat(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let lineStream = try await streamLineResponse(for: request)
        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)
        let model = request.model

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await processAnthropicChatChunks(
                        lineStream, continuation: continuation, id: id, created: created, model: model
                    )
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func processAnthropicChatChunks(
        _ lineStream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        id: String, created: Int64, model: String
    ) async throws {
        var finishReason: String?
        for try await line in lineStream {
            guard
                let payload = SSELineParser.payload(from: line),
                let event = try? JSONCoding.decode(AnthropicStreamEvent.self, from: payload) else
            {
                continue
            }

            switch event.type {
            case "content_block_delta":
                if let text = event.delta?.text, !text.isEmpty {
                    continuation.yield(OpenAIModels.ChatCompletionChunk(
                        id: id, created: created, model: model,
                        choices: [OpenAIModels.ChunkChoice(
                            index: 0,
                            delta: OpenAIModels.Delta(content: text)
                        )]
                    ))
                }
            case "message_delta":
                finishReason = Self.mappedStopReason(event.delta?.stopReason)
            case "message_stop":
                continuation.yield(OpenAIModels.ChatCompletionChunk(
                    id: id, created: created, model: model,
                    choices: [OpenAIModels.ChunkChoice(
                        index: 0,
                        delta: OpenAIModels.Delta(),
                        finishReason: finishReason ?? "stop"
                    )]
                ))
                continuation.finish()
                return
            default:
                break
            }
        }
        continuation.finish()
    }

    public func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        let lineStream = try await streamLineResponse(for: request)

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await processAnthropicStreamEvents(lineStream, continuation: continuation)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func processAnthropicStreamEvents(
        _ lineStream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) async throws {
        var state = AnthropicNormalizedStreamState()
        for try await line in lineStream {
            guard
                let payload = SSELineParser.payload(from: line),
                let event = try? JSONCoding.decode(AnthropicStreamEvent.self, from: payload) else
            {
                continue
            }
            if state.handle(event, continuation: continuation) {
                continuation.finish()
                return
            }
        }
        continuation.finish()
    }

    private static func mappedStopReason(_ reason: String?) -> String? {
        switch reason {
        case "end_turn": "stop"
        case "max_tokens": "length"
        case let value?: value
        case nil: nil
        }
    }
}

private struct AnthropicNormalizedStreamState {
    var finishReason: String?
    var toolNameByIndex: [Int: String] = [:]
    var toolArgsByIndex: [Int: String] = [:]

    mutating func handle(
        _ event: AnthropicStreamEvent,
        continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) -> Bool {
        switch event.type {
        case "content_block_start":
            startToolUseBlockIfPresent(event)
        case "content_block_delta":
            yieldDelta(event, continuation: continuation)
        case "content_block_stop":
            finishToolUseBlockIfPresent(event, continuation: continuation)
        case "message_delta":
            finishReason = mappedStopReason(event.delta?.stopReason)
        case "message_stop":
            continuation.yield(.finish(reason: finishReason))
            return true
        default:
            break
        }
        return false
    }

    private mutating func startToolUseBlockIfPresent(_ event: AnthropicStreamEvent) {
        guard
            let index = event.index,
            event.contentBlock?.type == "tool_use",
            let toolName = event.contentBlock?.name else { return }
        toolNameByIndex[index] = toolName
        toolArgsByIndex[index] = ""
    }

    private mutating func finishToolUseBlockIfPresent(
        _ event: AnthropicStreamEvent,
        continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) {
        guard let index = event.index, let toolName = toolNameByIndex[index] else { return }
        continuation.yield(.toolInvocation(name: toolName, argsJSON: toolArgsByIndex[index] ?? "{}"))
        toolNameByIndex.removeValue(forKey: index)
        toolArgsByIndex.removeValue(forKey: index)
    }

    private func mappedStopReason(_ reason: String?) -> String? {
        switch reason {
        case "end_turn": "stop"
        case "max_tokens": "length"
        case let value?: value
        case nil: nil
        }
    }

    private mutating func yieldDelta(
        _ event: AnthropicStreamEvent,
        continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) {
        guard let deltaType = event.delta?.type else { return }
        if deltaType == "thinking_delta", let thinking = event.delta?.thinking, !thinking.isEmpty {
            continuation.yield(.reasoning(thinking))
        } else if deltaType == "text_delta", let text = event.delta?.text, !text.isEmpty {
            continuation.yield(.content(text))
        } else if deltaType == "input_json_delta", let index = event.index, let partial = event.delta?.partialJson {
            toolArgsByIndex[index, default: ""] += partial
        }
    }
}

private struct AnthropicContentBlock: Decodable {
    let type: String
    let name: String?
}

private struct AnthropicStreamEvent: Decodable {
    let type: String
    let index: Int?
    let delta: AnthropicStreamDelta?
    let contentBlock: AnthropicContentBlock?

    enum CodingKeys: String, CodingKey {
        case type, index, delta
        case contentBlock = "content_block"
    }
}

private struct AnthropicStreamDelta: Decodable {
    let type: String?
    let text: String?
    let thinking: String?
    let stopReason: String?
    let partialJson: String?

    enum CodingKeys: String, CodingKey {
        case type, text, thinking
        case stopReason = "stop_reason"
        case partialJson = "partial_json"
    }
}
