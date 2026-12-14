import Foundation
import LLMServerModels

public struct OpenAIProvider: ProviderService {
    public let providerName: String
    let baseURL: String
    private let apiKey: String
    private let customHeaders: [String: String]
    private let toolResultFields: [String: ToolResultField]
    let chatTransport: any HTTPTransport
    private let modelListTransport: any HTTPTransport

    public init(
        baseURL: String,
        apiKey: String,
        name: String = "openai",
        headers: [String: String] = [:],
        toolResultFields: [String: ToolResultField] = [:],
        transport: (any HTTPTransport)? = nil,
        modelListTransport: (any HTTPTransport)? = nil
    ) {
        providerName = name
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.apiKey = apiKey
        customHeaders = headers
        self.toolResultFields = toolResultFields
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

    func encodedBody(
        for request: OpenAIModels.ChatCompletionRequest, stream: Bool
    ) throws -> Data {
        let data = try JSONCoding.encode(request.with(stream: stream))
        guard toolResultField(for: request.model) == .output else { return data }
        return try Self.movingToolResultsToOutput(data)
    }

    /// Unlisted models keep the standard `content` key. An exact model match
    /// wins; otherwise the longest configured prefix (provider model ids may
    /// carry a date or variant suffix).
    private func toolResultField(for model: String) -> ToolResultField {
        if let exact = toolResultFields[model] { return exact }
        let prefix = toolResultFields
            .filter { !$0.key.isEmpty && model.hasPrefix($0.key) }
            .max { $0.key.count < $1.key.count }
        return prefix?.value ?? .content
    }

    /// Responses-backed gateways read a tool result's `output` field; the
    /// standard chat shape carries it in `content`.
    private static func movingToolResultsToOutput(_ data: Data) throws -> Data {
        guard
            var root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            var messages = root["messages"] as? [[String: Any]] else { return data }
        var changed = false
        for index in messages.indices where (messages[index]["role"] as? String) == "tool" {
            guard let content = messages[index].removeValue(forKey: "content") else {
                continue
            }
            messages[index]["output"] = content
            changed = true
        }
        guard changed else { return data }
        root["messages"] = messages
        return try JSONSerialization.data(withJSONObject: root)
    }

    func makeChatRequest(for chatRequest: OpenAIModels.ChatCompletionRequest) throws -> URLRequest {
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
        httpRequest.httpBody = try encodedBody(for: request, stream: false)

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
}
