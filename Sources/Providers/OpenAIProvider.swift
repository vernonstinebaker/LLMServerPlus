import Foundation
import LLMServerModels

public struct OpenAIProvider: ProviderService {
    public let providerName: String
    private let baseURL: String
    private let apiKey: String
    private let chatTransport: any HTTPTransport
    private let modelListTransport: any HTTPTransport

    public init(
        baseURL: String,
        apiKey: String,
        name: String = "openai",
        transport: (any HTTPTransport)? = nil,
        modelListTransport: (any HTTPTransport)? = nil
    ) {
        providerName = name
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.apiKey = apiKey
        chatTransport = transport ?? URLSession.makePooledSession()
        self.modelListTransport = modelListTransport ?? transport ?? URLSession.makeModelListSession()
    }

    public func listModels() async throws -> [ModelInfo] {
        var request = URLRequest(url: URL(string: "\(baseURL)/models")!)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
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
            contextLength: $0.contextLength
        )
        }
    }

    private func makeChatRequest() -> URLRequest {
        var request = URLRequest(url: URL(string: "\(baseURL)/chat/completions")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        request.timeoutInterval = 120
        return request
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        var httpRequest = makeChatRequest()
        httpRequest.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: request.model,
            messages: request.messages,
            maxTokens: request.maxTokens,
            temperature: request.temperature,
            topP: request.topP,
            topK: request.topK,
            minP: request.minP,
            stream: false,
            stop: request.stop,
            tools: request.tools,
            toolChoice: request.toolChoice,
            responseFormat: request.responseFormat,
            includeReasoning: request.includeReasoning
        ))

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

    private func rawChunkStream(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        var httpRequest = makeChatRequest()
        httpRequest.httpBody = try JSONCoding.encode(OpenAIModels.ChatCompletionRequest(
            model: request.model,
            messages: request.messages,
            maxTokens: request.maxTokens,
            temperature: request.temperature,
            topP: request.topP,
            topK: request.topK,
            minP: request.minP,
            stream: true,
            stop: request.stop,
            tools: request.tools,
            toolChoice: request.toolChoice,
            responseFormat: request.responseFormat,
            includeReasoning: request.includeReasoning
        ))

        let (lineStream, response) = try await chatTransport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("OpenAI stream failed (HTTP \(code))")
        }

        return AsyncThrowingStream { continuation in
            Task {
                do {
                    for try await line in lineStream {
                        guard let payload = SSELineParser.payload(from: line) else { continue }
                        if payload == SSELineParser.donePayload {
                            continuation.finish()
                            return
                        }
                        if let chunk = try? JSONCoding.decode(OpenAIModels.ChatCompletionChunk.self, from: payload) {
                            continuation.yield(chunk)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    public func streamChat(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        let chunks = try await rawChunkStream(request: request)
        return AsyncThrowingStream { continuation in
            Task {
                do {
                    for try await chunk in chunks {
                        let sanitizedChoices = chunk.choices.map { choice in
                            OpenAIModels.ChunkChoice(
                                index: choice.index,
                                delta: OpenAIModels.Delta(
                                    role: choice.delta.role,
                                    content: choice.delta.content,
                                    reasoningContent: choice.delta.reasoningContent,
                                    toolCalls: choice.delta.toolCalls
                                ),
                                finishReason: choice.finishReason
                            )
                        }
                        continuation.yield(OpenAIModels.ChatCompletionChunk(
                            id: chunk.id, created: chunk.created, model: chunk.model, choices: sanitizedChoices
                        ))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    public func streamNormalizedEvents(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
        let chunks = try await rawChunkStream(request: request)
        return AsyncThrowingStream { continuation in
            Task {
                do {
                    for try await chunk in chunks {
                        guard let choice = chunk.choices.first else { continue }
                        if let reasoning = choice.delta.reasoningContent, !reasoning.isEmpty {
                            continuation.yield(.reasoning(reasoning))
                        }
                        if let text = choice.delta.content, !text.isEmpty {
                            continuation.yield(.content(text))
                        }
                        if let reason = choice.finishReason {
                            continuation.yield(.finish(reason: reason))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
}
