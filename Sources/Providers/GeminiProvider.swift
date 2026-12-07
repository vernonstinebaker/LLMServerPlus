import Foundation
import LLMServerModels

public struct GeminiProvider: ProviderService {
    public let providerName: String
    private let baseURL: String
    private let apiKey: String
    private let customHeaders: [String: String]
    private let chatTransport: any HTTPTransport
    private let modelListTransport: any HTTPTransport

    public init(
        baseURL: String,
        apiKey: String,
        name: String = "gemini",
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

    /// Builds a Gemini endpoint URL with the model path percent-encoded and
    /// the API key attached as a properly escaped query item.
    private func endpointURL(path: String, query: [String: String]) -> URL? {
        var components = URLComponents(string: "\(baseURL)\(path)")
        components?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components?.url
    }

    public func listModels() async throws -> [ModelInfo] {
        guard let url = endpointURL(path: "/v1beta/models", query: ["key": apiKey]) else {
            throw ProviderError.requestFailed("invalid models URL: \(baseURL)")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        ProviderRequestHeaders.apply(to: &request, configured: customHeaders)

        let (data, response) = try await modelListTransport.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("Gemini models list failed (HTTP \(code))")
        }

        let decoded = try JSONCoding.decode(GeminiModelsListResponse.self, from: data)
        return decoded.models
            .filter { $0.supportedGenerationMethods.contains("generateContent") }
            .map { ModelInfo(
                id: "\(providerName)/\($0.name.replacingOccurrences(of: "models/", with: ""))",
                name: $0.displayName,
                path: "",
                sizeBytes: 0,
                format: .safetensors
            )
            }
    }

    private func makeGenerateRequest(model: String, stream: Bool) throws -> URLRequest {
        var pathComponent = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        pathComponent = "models/\(pathComponent)"
        let query: [String: String] = stream
            ? ["key": apiKey, "alt": "sse"]
            : ["key": apiKey]
        guard
            let url = endpointURL(
                path: "/v1beta/\(pathComponent):\(stream ? "streamGenerateContent" : "generateContent")",
                query: query
            ) else
        {
            throw ProviderError.requestFailed("invalid generate URL for model: \(model)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        ProviderRequestHeaders.apply(to: &request, configured: customHeaders)
        request.timeoutInterval = 120
        return request
    }

    private func chatHTTPRequest(_ request: OpenAIModels.ChatCompletionRequest, stream: Bool) throws -> URLRequest {
        var httpRequest = try makeGenerateRequest(model: request.model, stream: stream)
        ProviderRequestHeaders.apply(
            to: &httpRequest,
            configured: customHeaders,
            chatRequest: request
        )
        httpRequest.httpBody = try JSONCoding.encode(GeminiFormatMapper.openAIToGeminiRequest(request))
        return httpRequest
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        let httpRequest = try chatHTTPRequest(request, stream: false)

        let (data, response) = try await chatTransport.data(for: httpRequest)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.requestFailed("No HTTP response")
        }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "unknown"
            throw ProviderError.requestFailed("Gemini chat failed (HTTP \(http.statusCode)): \(body.prefix(200))")
        }

        let geminiResponse = try JSONCoding.decode(GeminiModels.GenerateContentResponse.self, from: data)
        return GeminiFormatMapper.geminiResponseToOpenAI(geminiResponse, model: request.model)
    }

    public func streamChat(
        request: OpenAIModels
            .ChatCompletionRequest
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
            guard
                let payload = SSELineParser.payload(from: line),
                let chunk = try? JSONCoding.decode(
                    GeminiModels.GenerateContentResponse.self, from: payload
                ) else { continue }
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
        let mappedReason: String = switch lastFinishReason {
        case "STOP": "stop"
        case "MAX_TOKENS": "length"
        case let r?: r.lowercased()
        case nil: "stop"
        }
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
        request: OpenAIModels
            .ChatCompletionRequest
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
                    try await processGeminiStreamForEvents(
                        lineStream, continuation: continuation
                    )
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func processGeminiStreamForEvents(
        _ lineStream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) async throws {
        var lastFinishReason: String?
        var emittedToolCalls = false
        for try await line in lineStream {
            guard
                let payload = SSELineParser.payload(from: line),
                let chunk = try? JSONCoding.decode(
                    GeminiModels.GenerateContentResponse.self, from: payload
                ) else { continue }
            if let geminiReason = chunk.candidates?.first?.finishReason {
                lastFinishReason = geminiReason
            }
            guard let parts = chunk.candidates?.first?.content?.parts else { continue }
            for part in parts {
                if let call = part.functionCall, !emittedToolCalls {
                    continuation.yield(
                        .toolInvocation(name: call.name, argsJSON: call.args ?? "{}")
                    )
                    emittedToolCalls = true
                    continue
                }
                guard let text = part.text, !text.isEmpty else { continue }
                continuation.yield(part.thought == true ? .reasoning(text) : .content(text))
            }
        }
        let mappedReason: String? = switch lastFinishReason {
        case "STOP": emittedToolCalls ? "tool_calls" : "stop"
        case "MAX_TOKENS": "length"
        case let r?: r.lowercased()
        case nil: nil
        }
        continuation.yield(.finish(reason: mappedReason))
        continuation.finish()
    }
}

private struct GeminiModelsListResponse: Decodable {
    let models: [GeminiModel]
}

private struct GeminiModel: Decodable {
    let name: String
    let displayName: String
    let supportedGenerationMethods: [String]
}
