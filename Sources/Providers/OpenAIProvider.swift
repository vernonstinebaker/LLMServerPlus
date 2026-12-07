import Foundation
import LLMServerModels

public struct OpenAIProvider: ProviderService {
    public let providerName: String
    private let baseURL: String
    private let apiKey: String
    private let customHeaders: [String: String]
    private let chatTransport: any HTTPTransport
    private let modelListTransport: any HTTPTransport

    public init(
        baseURL: String,
        apiKey: String,
        name: String = "openai",
        headers: [String: String] = [:],
        transport: (any HTTPTransport)? = nil,
        modelListTransport: (any HTTPTransport)? = nil
    ) {
        providerName = name
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.apiKey = apiKey
        customHeaders = headers
        chatTransport = transport ?? URLSession.makePooledSession()
        self.modelListTransport = modelListTransport ?? transport ?? URLSession.makeModelListSession()
    }

    public func listModels() async throws -> [ModelInfo] {
        guard let url = URL(string: "\(baseURL)/models") else {
            throw ProviderError.requestFailed("invalid models URL: \(baseURL)/models")
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        ProviderRequestHeaders.apply(to: &request, configured: customHeaders)
        request.timeoutInterval = 30

        let (data, response) = try await modelListTransport.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("OpenAI models list failed (HTTP \(code))")
        }

        let decoded = try JSONCoding.decode(OpenAIModels.ModelsResponse.self, from: data)
        return decoded.data.map { ModelInfo(
            id: "\(providerName)/\($0.id)",
            name: $0.id,
            path: "",
            sizeBytes: 0,
            format: .safetensors,
            contextLength: $0.contextLength,
            capabilities: $0.capabilities ?? .textGeneration
        )
        }
    }

    private func makeChatRequest(for chatRequest: OpenAIModels.ChatCompletionRequest) throws -> URLRequest {
        guard let url = URL(string: "\(baseURL)/chat/completions") else {
            throw ProviderError.requestFailed("invalid chat URL: \(baseURL)/chat/completions")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        ProviderRequestHeaders.apply(to: &request, configured: customHeaders, chatRequest: chatRequest)
        request.timeoutInterval = 120
        return request
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        var httpRequest = try makeChatRequest(for: request)
        httpRequest.httpBody = try JSONCoding.encode(request.with(stream: false))

        let (data, response) = try await chatTransport.data(for: httpRequest)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.requestFailed("No HTTP response")
        }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "unknown"
            throw ProviderError.requestFailed("OpenAI chat failed (HTTP \(http.statusCode)): \(body.prefix(200))")
        }

        return try JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: data)
    }

    private func rawChunkStream(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.StreamChunk, Error> {
        var httpRequest = try makeChatRequest(for: request)
        httpRequest.httpBody = try JSONCoding.encode(request.with(stream: true))

        let (lineStream, response) = try await chatTransport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("OpenAI stream failed (HTTP \(code))")
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in lineStream {
                        guard let payload = SSELineParser.payload(from: line) else { continue }
                        if payload == SSELineParser.donePayload {
                            continuation.finish()
                            return
                        }
                        if let errorPayload = Self.upstreamError(from: payload) {
                            continuation.finish(throwing: ProviderError.requestFailed(
                                "OpenAI stream error: \(errorPayload)"
                            ))
                            return
                        }
                        if let chunk = try? JSONCoding.decode(OpenAIModels.StreamChunk.self, from: payload) {
                            continuation.yield(chunk)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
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
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let chunks = try await rawChunkStream(request: request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await chunk in chunks {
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
                        continuation.yield(OpenAIModels.ChatCompletionChunk(
                            id: chunk.id ?? "chatcmpl-unknown",
                            created: chunk.created ?? 0,
                            model: chunk.model ?? request.model,
                            choices: sanitizedChoices,
                            usage: chunk.usage
                        ))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func streamNormalizedEvents(
        request: OpenAIModels
            .ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error> {
        let chunks = try await rawChunkStream(request: request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var toolCallsByName: [Int: String] = [:]
                    var toolArgumentsByIndex: [Int: String] = [:]
                    for try await chunk in chunks {
                        guard let choice = chunk.choices?.first else { continue }
                        if let reasoning = choice.delta.reasoningContent, !reasoning.isEmpty {
                            continuation.yield(.reasoning(reasoning))
                        }
                        if let text = choice.delta.content, !text.isEmpty {
                            continuation.yield(.content(text))
                        }
                        for fragment in choice.delta.toolCalls ?? [] {
                            let index = fragment.index ?? 0
                            if let name = fragment.function?.name, !name.isEmpty {
                                toolCallsByName[index] = name
                            }
                            if let arguments = fragment.function?.arguments {
                                toolArgumentsByIndex[index, default: ""] += arguments
                            }
                        }
                        if let reason = choice.finishReason {
                            for index in toolCallsByName.keys.sorted() {
                                let name = toolCallsByName[index] ?? "unknown"
                                let args = toolArgumentsByIndex[index] ?? "{}"
                                continuation.yield(.toolInvocation(name: name, argsJSON: args))
                            }
                            continuation.yield(.finish(reason: reason))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
