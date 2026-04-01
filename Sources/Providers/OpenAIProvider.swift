import Foundation
import LLMServerModels

public struct OpenAIProvider: ProviderService {
    public let providerName: String
    private let baseURL: String
    private let apiKey: String
    private let transport: any HTTPTransport

    public static func makePooledSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 20
        config.timeoutIntervalForRequest = 120
        config.httpShouldUsePipelining = true
        return URLSession(configuration: config)
    }

    public init(baseURL: String, apiKey: String, name: String = "openai", transport: (any HTTPTransport)? = nil) {
        self.providerName = name
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.apiKey = apiKey
        self.transport = transport ?? OpenAIProvider.makePooledSession()
    }

    public func listModels() async throws -> [ModelInfo] {
        var request = URLRequest(url: URL(string: "\(baseURL)/models")!)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        request.timeoutInterval = 30

        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("OpenAI models list failed (HTTP \(code))")
        }

        let decoded = try JSONCoding.decode(OpenAIModelsListResponse.self, from: data)
        return decoded.data.map { ModelInfo(
            id: "\(providerName)/\($0.id)",
            name: $0.id,
            path: "",
            sizeBytes: 0,
            format: .safetensors
        )}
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

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        var httpRequest = makeChatRequest()
        httpRequest.httpBody = try JSONCoding.encode(ProxyChatRequest(request: request, stream: false))

        let (data, response) = try await transport.data(for: httpRequest)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.requestFailed("No HTTP response")
        }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "unknown"
            throw ProviderError.requestFailed("OpenAI chat failed (HTTP \(http.statusCode)): \(body.prefix(200))")
        }

        return try JSONCoding.decode(OpenAIModels.ChatCompletionResponse.self, from: data)
    }

    public func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        var httpRequest = makeChatRequest()
        httpRequest.httpBody = try JSONCoding.encode(ProxyChatRequest(request: request, stream: true))

        let (lineStream, response) = try await transport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("OpenAI stream failed (HTTP \(code))")
        }

        return AsyncThrowingStream { continuation in
            Task {
                do {
                    let dataPrefix = Data([100, 97, 116, 97, 58, 32]) // "data: "
                    let doneBytes = Data([91, 68, 79, 78, 69, 93]) // "[DONE]"
                    for try await line in lineStream {
                        guard line.starts(with: dataPrefix) else { continue }
                        let payloadData = line.dropFirst(6)
                        if payloadData == doneBytes {
                            continuation.finish()
                            return
                        }
                        if let chunk = try? JSONCoding.decode(OpenAIModels.ChatCompletionChunk.self, from: payloadData) {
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
    let tools: [OpenAIModels.ToolDefinition]?
    let toolChoice: OpenAIModels.ToolChoice?
    let responseFormat: OpenAIModels.ResponseFormat?

    enum CodingKeys: String, CodingKey {
        case model, messages, temperature, stream, stop, tools
        case maxTokens = "max_tokens"
        case topP = "top_p"
        case toolChoice = "tool_choice"
        case responseFormat = "response_format"
    }

    init(request: OpenAIModels.ChatCompletionRequest, stream: Bool) {
        self.model = request.model
        self.messages = request.messages
        self.maxTokens = request.maxTokens
        self.temperature = request.temperature
        self.topP = request.topP
        self.stream = stream
        self.stop = request.stop
        self.tools = request.tools
        self.toolChoice = request.toolChoice
        self.responseFormat = request.responseFormat
    }
}
