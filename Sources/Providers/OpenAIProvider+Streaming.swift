import Foundation
import LLMServerModels

extension OpenAIProvider {
    private func rawChunkStream(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.StreamChunk, Error> {
        var httpRequest = try makeChatRequest(for: request)
        httpRequest.httpBody = try encodedBody(for: request, stream: true)

        let (lineStream, response) = try await chatTransport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let detail = await Self.readStreamErrorBody(lineStream)
            throw ProviderError.requestFailed("OpenAI stream failed (HTTP \(code))\(detail)")
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                await Self.forwardRawChunks(lineStream: lineStream, continuation: continuation)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func readStreamErrorBody(
        _ lineStream: AsyncThrowingStream<Data, Error>
    ) async -> String {
        var body = ""
        do {
            for try await chunk in lineStream {
                body += String(data: chunk, encoding: .utf8) ?? ""
                if body.utf8.count >= 200 { break }
            }
        } catch {
            body = ""
        }
        return body.isEmpty ? "" : ": \(body.prefix(200))"
    }

    private static func forwardRawChunks(
        lineStream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<OpenAIModels.StreamChunk, Error>.Continuation
    ) async {
        do {
            for try await line in lineStream {
                guard let payload = SSELineParser.payload(from: line) else { continue }
                if payload == SSELineParser.donePayload {
                    continuation.finish()
                    return
                }
                if let chunk = try? JSONCoding.decode(OpenAIModels.StreamChunk.self, from: payload) {
                    if chunk.choices == nil, finishWithUpstreamErrorIfPresent(payload, on: continuation) {
                        return
                    }
                    continuation.yield(chunk)
                } else if finishWithUpstreamErrorIfPresent(payload, on: continuation) {
                    return
                }
            }
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private static func finishWithUpstreamErrorIfPresent(
        _ payload: Data,
        on continuation: AsyncThrowingStream<OpenAIModels.StreamChunk, Error>.Continuation
    ) -> Bool {
        guard let errorPayload = upstreamError(from: payload) else { return false }
        continuation.finish(throwing: ProviderError.requestFailed(
            "OpenAI stream error: \(errorPayload)"
        ))
        return true
    }

    private static func upstreamError(from payload: Data) -> String? {
        guard
            let obj = try? JSONCoding.decode(JSONValue.self, from: payload),
            case let .object(dict) = obj,
            let errorValue = dict["error"] else
        {
            return nil
        }
        return "\(errorValue)"
    }

    public func streamChat(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let chunks = try await rawChunkStream(request: request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await chunk in chunks {
                        continuation.yield(Self.sanitizeChunk(chunk, fallbackModel: request.model))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func sanitizeChunk(
        _ chunk: OpenAIModels.StreamChunk,
        fallbackModel: String
    ) -> OpenAIModels.ChatCompletionChunk {
        let sanitizedChoices = (chunk.choices ?? []).map { choice in
            OpenAIModels.ChunkChoice(
                index: choice.index ?? 0,
                delta: OpenAIModels.Delta(
                    role: choice.delta.role,
                    content: choice.delta.content,
                    reasoningContent: choice.delta.reasoningContent,
                    toolCalls: choice.delta.toolCalls?.map { fragment in
                        OpenAIModels.ToolCall(
                            index: fragment.index,
                            id: fragment.id ?? "",
                            type: fragment.type ?? "function",
                            function: OpenAIModels.FunctionCall(
                                name: fragment.function?.name ?? "",
                                arguments: fragment.function?.arguments ?? ""
                            )
                        )
                    }
                ),
                finishReason: choice.finishReason
            )
        }
        return OpenAIModels.ChatCompletionChunk(
            id: chunk.id ?? "chatcmpl-unknown",
            created: chunk.created ?? 0,
            model: chunk.model ?? fallbackModel,
            choices: sanitizedChoices,
            usage: chunk.usage
        )
    }

    public func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        let chunks = try await rawChunkStream(request: request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var toolCalls: [Int: (name: String, arguments: String?)] = [:]
                    for try await chunk in chunks {
                        guard let choice = chunk.choices?.first else { continue }
                        Self.emitNormalizedChoice(
                            choice,
                            toolCalls: &toolCalls,
                            continuation: continuation
                        )
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func emitNormalizedChoice(
        _ choice: OpenAIModels.StreamChunkChoice,
        toolCalls: inout [Int: (name: String, arguments: String?)],
        continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) {
        if let reasoning = choice.delta.reasoningContent, !reasoning.isEmpty {
            continuation.yield(.reasoning(reasoning))
        }
        if let text = choice.delta.content, !text.isEmpty {
            continuation.yield(.content(text))
        }
        for fragment in choice.delta.toolCalls ?? [] {
            let index = fragment.index ?? 0
            var entry = toolCalls[index] ?? (name: "unknown", arguments: nil)
            if let name = fragment.function?.name, !name.isEmpty {
                entry.name = name
            }
            if let arguments = fragment.function?.arguments {
                entry.arguments = (entry.arguments ?? "") + arguments
            }
            toolCalls[index] = entry
        }
        guard let reason = choice.finishReason else { return }
        for index in toolCalls.keys.sorted() {
            let entry = toolCalls[index]
            continuation.yield(.toolInvocation(
                name: entry?.name ?? "unknown",
                argsJSON: entry?.arguments ?? "{}"
            ))
        }
        continuation.yield(.finish(reason: reason))
    }
}
