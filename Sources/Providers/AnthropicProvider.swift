import Foundation
import LLMServerModels

public struct AnthropicProvider: ProviderService {
    public let providerName: String
    let baseURL: String
    private let apiKey: String
    private let customHeaders: [String: String]
    let chatTransport: any HTTPTransport
    private let modelListTransport: any HTTPTransport

    public init(
        baseURL: String,
        apiKey: String,
        name: String = "anthropic",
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
        guard let modelsURL = URL(string: "\(baseURL)/models") else {
            throw ProviderError.requestFailed("invalid models URL: \(baseURL)/models")
        }
        var request = URLRequest(url: modelsURL)
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        ProviderRequestHeaders.apply(to: &request, configured: customHeaders)
        request.timeoutInterval = 30

        let (data, response) = try await modelListTransport.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("Anthropic models list failed (HTTP \(code))")
        }

        let decoded = try JSONCoding.decode(AnthropicModelsListResponse.self, from: data)
        return decoded.data.map { ModelInfo(
            id: "\(providerName)/\($0.id)",
            name: $0.id,
            path: "",
            sizeBytes: 0,
            format: .safetensors
        )
        }
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels
        .ChatCompletionResponse
    {
        guard let messagesURL = URL(string: "\(baseURL)/messages") else {
            throw ProviderError.requestFailed("invalid messages URL: \(baseURL)/messages")
        }
        var httpRequest = URLRequest(url: messagesURL)
        httpRequest.httpMethod = "POST"
        makeMessagesHTTPHeaders(&httpRequest, for: request)
        httpRequest.httpBody = try JSONCoding.encode(AnthropicFormatMapper.openAIRequestToAnthropic(
            request,
            stream: false
        ))

        let (data, response) = try await chatTransport.data(for: httpRequest)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.requestFailed("No HTTP response")
        }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "unknown"
            throw ProviderError.requestFailed("Anthropic chat failed (HTTP \(http.statusCode)): \(body.prefix(200))")
        }

        let anthropicResponse = try JSONCoding.decode(AnthropicModels.MessagesResponse.self, from: data)
        return AnthropicFormatMapper.anthropicResponseToOpenAI(anthropicResponse, model: request.model)
    }

    func makeMessagesHTTPHeaders(
        _ httpRequest: inout URLRequest,
        for chatRequest: OpenAIModels.ChatCompletionRequest
    ) {
        httpRequest.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        httpRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        httpRequest.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        httpRequest.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        ProviderRequestHeaders.apply(
            to: &httpRequest,
            configured: customHeaders,
            chatRequest: chatRequest
        )
        httpRequest.timeoutInterval = 120
    }
}

private struct AnthropicModelsListResponse: Decodable {
    let data: [AnthropicModelEntry]
}

private struct AnthropicModelEntry: Decodable {
    let id: String
}
