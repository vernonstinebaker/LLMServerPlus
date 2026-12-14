import Foundation
import LLMServerModels

extension GeminiProvider {
    public func streamChat(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let httpRequest = try chatHTTPRequest(request, stream: true)

        let (lineStream, response) = try await chatTransport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("Gemini stream failed (HTTP \(code))")
        }

        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await processGeminiStreamForChat(
                        lineStream, continuation: continuation,
                        id: id, created: created, model: request.model
                    )
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func processGeminiStreamForChat(
        _ lineStream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        id: String, created: Int64, model: String
    ) async throws {
        var lastFinishReason: String?
        for try await line in lineStream {
            guard let chunk = Self.decodeGeminiChunk(from: line) else { continue }
            if let geminiReason = chunk.candidates?.first?.finishReason {
                lastFinishReason = geminiReason
            }
            let text = chunk.candidates?.first?.content?.parts
                .filter { $0.thought != true }
                .compactMap(\.text)
                .joined()
                ?? ""
            guard !text.isEmpty else { continue }
            continuation.yield(OpenAIModels.ChatCompletionChunk(
                id: id, created: created, model: model,
                choices: [OpenAIModels.ChunkChoice(
                    index: 0,
                    delta: OpenAIModels.Delta(content: text)
                )]
            ))
        }
        let mappedReason = Self.mappedFinishReason(lastFinishReason, emittedToolCalls: false) ?? "stop"
        continuation.yield(OpenAIModels.ChatCompletionChunk(
            id: id, created: created, model: model,
            choices: [OpenAIModels.ChunkChoice(
                index: 0,
                delta: OpenAIModels.Delta(),
                finishReason: mappedReason
            )]
        ))
        continuation.finish()
    }

    public func streamNormalizedEvents(
        request: OpenAIModels.ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        let httpRequest = try chatHTTPRequest(request, stream: true)

        let (lineStream, response) = try await chatTransport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("Gemini stream failed (HTTP \(code))")
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await processGeminiStreamForEvents(lineStream, continuation: continuation)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func processGeminiStreamForEvents(
        _ lineStream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) async throws {
        var lastFinishReason: String?
        var emittedToolCalls = false
        for try await line in lineStream {
            guard let chunk = Self.decodeGeminiChunk(from: line) else { continue }
            if let geminiReason = chunk.candidates?.first?.finishReason {
                lastFinishReason = geminiReason
            }
            if let parts = chunk.candidates?.first?.content?.parts {
                Self.emitNormalizedParts(
                    parts,
                    emittedToolCalls: &emittedToolCalls,
                    continuation: continuation
                )
            }
        }
        let mappedReason = Self.mappedFinishReason(lastFinishReason, emittedToolCalls: emittedToolCalls)
        continuation.yield(.finish(reason: mappedReason))
        continuation.finish()
    }

    private static func decodeGeminiChunk(from line: Data) -> GeminiModels.GenerateContentResponse? {
        guard let payload = SSELineParser.payload(from: line) else { return nil }
        return try? JSONCoding.decode(GeminiModels.GenerateContentResponse.self, from: payload)
    }

    private static func emitNormalizedParts(
        _ parts: [GeminiModels.Part],
        emittedToolCalls: inout Bool,
        continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) {
        for part in parts {
            if let call = part.functionCall, !emittedToolCalls {
                continuation.yield(.toolInvocation(name: call.name, argsJSON: call.args ?? "{}"))
                emittedToolCalls = true
                continue
            }
            guard let text = part.text, !text.isEmpty else { continue }
            continuation.yield(part.thought == true ? .reasoning(text) : .content(text))
        }
    }

    private static func mappedFinishReason(_ reason: String?, emittedToolCalls: Bool) -> String? {
        switch reason {
        case "STOP": emittedToolCalls ? "tool_calls" : "stop"
        case "MAX_TOKENS": "length"
        case let r?: r.lowercased()
        case nil: nil
        }
    }
}
