import Foundation
import LLMServerModels

public struct GeminiProvider: ProviderService {
    public let providerName: String
    private let baseURL: String
    private let apiKey: String
    private let customHeaders: [String: String]
    let chatTransport: any HTTPTransport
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

    func chatHTTPRequest(_ request: OpenAIModels.ChatCompletionRequest, stream: Bool) throws -> URLRequest {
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
}

private struct GeminiModelsListResponse: Decodable {
    let models: [GeminiModel]
}

private struct GeminiModel: Decodable {
    let name: String
    let displayName: String
    let supportedGenerationMethods: [String]
}
