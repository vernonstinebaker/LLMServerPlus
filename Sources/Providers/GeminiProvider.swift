import Foundation
import LLMServerModels

public struct GeminiProvider: ProviderService {
    public let providerName: String
    private let baseURL: String
    private let apiKey: String
    private let transport: any HTTPTransport

    public init(baseURL: String, apiKey: String, name: String = "gemini", transport: any HTTPTransport = URLSession.shared) {
        self.providerName = name
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.apiKey = apiKey
        self.transport = transport
    }

    public func listModels() async throws -> [ModelInfo] {
        var request = URLRequest(url: URL(string: "\(baseURL)/models?key=\(apiKey)")!)
        request.timeoutInterval = 30

        let (data, response) = try await transport.data(for: request)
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
            )}
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        let contents = openAIToGeminiContents(request)
        let geminiRequest = GeminiGenerateRequest(
            contents: contents,
            generationConfig: .init(
                temperature: request.temperature,
                topP: request.topP,
                maxOutputTokens: request.maxTokens,
                stopSequences: request.stop
            )
        )

        var httpRequest = URLRequest(url: URL(string: "\(baseURL)/models/\(request.model):generateContent?key=\(apiKey)")!)
        httpRequest.httpMethod = "POST"
        httpRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        httpRequest.timeoutInterval = 120
        httpRequest.httpBody = try JSONCoding.encode(geminiRequest)

        let (data, response) = try await transport.data(for: httpRequest)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.requestFailed("No HTTP response")
        }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "unknown"
            throw ProviderError.requestFailed("Gemini chat failed (HTTP \(http.statusCode)): \(body.prefix(200))")
        }

        let geminiResponse = try JSONCoding.decode(GeminiGenerateResponse.self, from: data)
        return geminiToOpenAI(geminiResponse, model: request.model)
    }

    public func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        let contents = openAIToGeminiContents(request)
        let geminiRequest = GeminiGenerateRequest(
            contents: contents,
            generationConfig: .init(
                temperature: request.temperature,
                topP: request.topP,
                maxOutputTokens: request.maxTokens,
                stopSequences: request.stop
            )
        )

        var httpRequest = URLRequest(url: URL(string: "\(baseURL)/models/\(request.model):streamGenerateContent?key=\(apiKey)&alt=sse")!)
        httpRequest.httpMethod = "POST"
        httpRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        httpRequest.timeoutInterval = 120
        httpRequest.httpBody = try JSONCoding.encode(geminiRequest)

        let (lineStream, response) = try await transport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("Gemini stream failed (HTTP \(code))")
        }

        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)

        return AsyncThrowingStream { continuation in
            Task {
                do {
                    for try await line in lineStream {
                        guard line.hasPrefix("data: ") else { continue }
                        let payload = String(line.dropFirst(6))
                        if let jsonData = payload.data(using: .utf8),
                           let chunk = try? JSONCoding.decode(GeminiStreamChunk.self, from: jsonData) {
                            let text = chunk.candidates?.first?.content?.parts?.first?.text ?? ""
                            if !text.isEmpty {
                                continuation.yield(OpenAIModels.ChatCompletionChunk(
                                    id: id, created: created, model: request.model,
                                    choices: [OpenAIModels.ChunkChoice(
                                        index: 0,
                                        delta: OpenAIModels.Delta(content: text)
                                    )]
                                ))
                            }
                        }
                    }
                    continuation.yield(OpenAIModels.ChatCompletionChunk(
                        id: id, created: created, model: request.model,
                        choices: [OpenAIModels.ChunkChoice(
                            index: 0,
                            delta: OpenAIModels.Delta(),
                            finishReason: "stop"
                        )]
                    ))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    // MARK: - Format Conversion

    private func openAIToGeminiContents(_ request: OpenAIModels.ChatCompletionRequest) -> [GeminiContent] {
        request.messages.map { msg in
            let parts: [GeminiPart]
            switch msg.content {
            case .text(let t):
                parts = [GeminiPart(text: t)]
            case .parts(let p):
                parts = p.map { GeminiPart(text: $0.text ?? "") }
            case .none:
                parts = []
            }
            let role = msg.role == "assistant" ? "model" : "user"
            return GeminiContent(role: role, parts: parts)
        }
    }

    private func geminiToOpenAI(_ response: GeminiGenerateResponse, model: String) -> OpenAIModels.ChatCompletionResponse {
        let text = response.candidates?.first?.content?.parts?.first?.text ?? ""
        let finishReason = response.candidates?.first?.finishReason ?? "STOP"
        let openAIFinish = finishReason == "STOP" ? "stop" : "length"

        return OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-\(UUID().uuidString.prefix(8))",
            created: Int64(Date().timeIntervalSince1970),
            model: model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: OpenAIModels.ChatMessage(role: "assistant", content: .text(text)),
                finishReason: openAIFinish
            )],
            usage: response.usageMetadata.map { u in
                OpenAIModels.Usage(
                    promptTokens: u.promptTokenCount ?? 0,
                    completionTokens: u.candidatesTokenCount ?? 0,
                    totalTokens: u.totalTokenCount ?? 0
                )
            }
        )
    }
}

// MARK: - Gemini API Types

private struct GeminiModelsListResponse: Decodable {
    let models: [GeminiModel]
}

private struct GeminiModel: Decodable {
    let name: String
    let displayName: String
    let supportedGenerationMethods: [String]
}

private struct GeminiGenerateRequest: Encodable {
    let contents: [GeminiContent]
    let generationConfig: GeminiGenerationConfig?
}

private struct GeminiGenerationConfig: Encodable {
    let temperature: Double?
    let topP: Double?
    let maxOutputTokens: Int?
    let stopSequences: [String]?

    enum CodingKeys: String, CodingKey {
        case temperature
        case topP = "topP"
        case maxOutputTokens = "maxOutputTokens"
        case stopSequences = "stopSequences"
    }
}

private struct GeminiContent: Codable {
    let role: String?
    let parts: [GeminiPart]?
}

private struct GeminiPart: Codable {
    let text: String?
}

private struct GeminiGenerateResponse: Decodable {
    let candidates: [GeminiCandidate]?
    let usageMetadata: GeminiUsage?
}

private struct GeminiCandidate: Decodable {
    let content: GeminiContent?
    let finishReason: String?
}

private struct GeminiUsage: Decodable {
    let promptTokenCount: Int?
    let candidatesTokenCount: Int?
    let totalTokenCount: Int?
}

private struct GeminiStreamChunk: Decodable {
    let candidates: [GeminiCandidate]?
    let usageMetadata: GeminiUsage?
}
