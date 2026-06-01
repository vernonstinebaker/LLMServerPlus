import Foundation
import LLMServerModels

public struct GeminiProvider: ProviderService {
    public let providerName: String
    private let baseURL: String
    private let apiKey: String
    private let chatTransport: any HTTPTransport
    private let modelListTransport: any HTTPTransport

    public init(
        baseURL: String,
        apiKey: String,
        name: String = "gemini",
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
        var request = URLRequest(url: URL(string: "\(baseURL)/models?key=\(apiKey)")!)
        request.timeoutInterval = 30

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

    private func makeGenerateRequest(model: String, stream: Bool) -> URLRequest {
        let endpoint = stream ? "streamGenerateContent?key=\(apiKey)&alt=sse" : "generateContent?key=\(apiKey)"
        var request = URLRequest(url: URL(string: "\(baseURL)/models/\(model):\(endpoint)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120
        return request
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        var httpRequest = makeGenerateRequest(model: request.model, stream: false)
        httpRequest.httpBody = try JSONCoding.encode(GeminiModels.GenerateContentRequest(
            contents: GeminiFormatMapper.openAIToGeminiContents(request),
            generationConfig: .init(
                temperature: request.temperature,
                topP: request.topP,
                maxOutputTokens: request.maxTokens,
                stopSequences: request.stop
            )
        ))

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

    public func streamChat(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        var httpRequest = makeGenerateRequest(model: request.model, stream: true)
        httpRequest.httpBody = try JSONCoding.encode(GeminiModels.GenerateContentRequest(
            contents: GeminiFormatMapper.openAIToGeminiContents(request),
            generationConfig: .init(
                temperature: request.temperature,
                topP: request.topP,
                maxOutputTokens: request.maxTokens,
                stopSequences: request.stop
            )
        ))

        let (lineStream, response) = try await chatTransport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("Gemini stream failed (HTTP \(code))")
        }

        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)

        return AsyncThrowingStream { continuation in
            Task {
                do {
                    try await processGeminiStreamForChat(
                        lineStream, continuation: continuation,
                        id: id, created: created, model: request.model
                    )
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private func processGeminiStreamForChat(
        _ lineStream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        id: String, created: Int64, model: String
    ) async throws {
        var lastFinishReason: String?
        for try await line in lineStream {
            guard let payload = SSELineParser.payload(from: line) else { continue }
            guard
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

    public func streamNormalizedEvents(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
        var httpRequest = makeGenerateRequest(model: request.model, stream: true)
        httpRequest.httpBody = try JSONCoding.encode(GeminiModels.GenerateContentRequest(
            contents: GeminiFormatMapper.openAIToGeminiContents(request),
            generationConfig: .init(
                temperature: request.temperature,
                topP: request.topP,
                maxOutputTokens: request.maxTokens,
                stopSequences: request.stop
            )
        ))

        let (lineStream, response) = try await chatTransport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("Gemini stream failed (HTTP \(code))")
        }

        return AsyncThrowingStream { continuation in
            Task {
                do {
                    try await processGeminiStreamForEvents(
                        lineStream, continuation: continuation
                    )
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func processGeminiStreamForEvents(
        _ lineStream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) async throws {
        var lastFinishReason: String?
        for try await line in lineStream {
            guard let payload = SSELineParser.payload(from: line) else { continue }
            guard
                let chunk = try? JSONCoding.decode(
                    GeminiModels.GenerateContentResponse.self, from: payload
                ) else { continue }
            if let geminiReason = chunk.candidates?.first?.finishReason {
                lastFinishReason = geminiReason
            }
            guard let parts = chunk.candidates?.first?.content?.parts else { continue }
            for part in parts {
                guard let text = part.text, !text.isEmpty else { continue }
                continuation.yield(part.thought == true ? .reasoning(text) : .content(text))
            }
        }
        let mappedReason: String? = switch lastFinishReason {
        case "STOP": "stop"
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
