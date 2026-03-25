import Foundation
import LLMServerModels

public struct OpenAIProvider: ProviderService {
    public let providerName: String
    private let baseURL: String
    private let apiKey: String
    private let session: URLSession

    public init(baseURL: String, apiKey: String, name: String = "openai") {
        self.providerName = name
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.apiKey = apiKey
        self.session = URLSession.shared
    }

    public func listModels() async throws -> [ModelInfo] {
        var request = URLRequest(url: URL(string: "\(baseURL)/models")!)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("OpenAI models list failed (HTTP \(code))")
        }

        let decoded = try JSONDecoder().decode(OpenAIModelsListResponse.self, from: data)
        return decoded.data.map { ModelInfo(
            id: "\(providerName)/\($0.id)",
            name: $0.id,
            path: "",
            sizeBytes: 0,
            format: .safetensors
        )}
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        var httpRequest = URLRequest(url: URL(string: "\(baseURL)/chat/completions")!)
        httpRequest.httpMethod = "POST"
        httpRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        httpRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        httpRequest.timeoutInterval = 120

        var mutableRequest = request
        httpRequest.httpBody = try JSONEncoder().encode(ProxyChatRequest(request: mutableRequest, stream: false))

        let (data, response) = try await session.data(for: httpRequest)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.requestFailed("No HTTP response")
        }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "unknown"
            throw ProviderError.requestFailed("OpenAI chat failed (HTTP \(http.statusCode)): \(body.prefix(200))")
        }

        return try JSONDecoder().decode(OpenAIModels.ChatCompletionResponse.self, from: data)
    }

    public func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        var httpRequest = URLRequest(url: URL(string: "\(baseURL)/chat/completions")!)
        httpRequest.httpMethod = "POST"
        httpRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        httpRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        httpRequest.timeoutInterval = 120

        httpRequest.httpBody = try JSONEncoder().encode(ProxyChatRequest(request: request, stream: true))

        let (asyncBytes, response) = try await session.bytes(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("OpenAI stream failed (HTTP \(code))")
        }

        return AsyncThrowingStream { continuation in
            Task {
                do {
                    for try await line in asyncBytes.lines {
                        guard line.hasPrefix("data: ") else { continue }
                        let payload = String(line.dropFirst(6))
                        if payload == "[DONE]" {
                            continuation.finish()
                            return
                        }
                        if let jsonData = payload.data(using: .utf8),
                           let chunk = try? JSONDecoder().decode(OpenAIModels.ChatCompletionChunk.self, from: jsonData) {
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
}

private struct OpenAIModelsListResponse: Decodable {
    let data: [OpenAIModelEntry]
}

private struct OpenAIModelEntry: Decodable {
    let id: String
}

private struct ProxyChatRequest: Encodable {
    let model: String
    let messages: [OpenAIModels.ChatMessage]
    let maxTokens: Int?
    let temperature: Double?
    let topP: Double?
    let stream: Bool
    let stop: [String]?

    enum CodingKeys: String, CodingKey {
        case model, messages, temperature, stream, stop
        case maxTokens = "max_tokens"
        case topP = "top_p"
    }

    init(request: OpenAIModels.ChatCompletionRequest, stream: Bool) {
        self.model = request.model
        self.messages = request.messages
        self.maxTokens = request.maxTokens
        self.temperature = request.temperature
        self.topP = request.topP
        self.stream = stream
        self.stop = request.stop
    }
}
