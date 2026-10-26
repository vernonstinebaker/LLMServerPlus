import Foundation
import LLMServerModels

public struct AnthropicProvider: ProviderService {
    public let providerName: String
    private let baseURL: String
    private let apiKey: String
    private let customHeaders: [String: String]
    private let chatTransport: any HTTPTransport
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
        for (header, value) in customHeaders {
            request.setValue(value, forHTTPHeaderField: header)
        }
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
        httpRequest.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        httpRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        httpRequest.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        httpRequest.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        for (header, value) in customHeaders {
            httpRequest.setValue(value, forHTTPHeaderField: header)
        }
        httpRequest.timeoutInterval = 120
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

    private func makeMessagesHTTPHeaders(_ httpRequest: inout URLRequest) {
        httpRequest.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        httpRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        httpRequest.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        httpRequest.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        for (header, value) in customHeaders {
            httpRequest.setValue(value, forHTTPHeaderField: header)
        }
        httpRequest.timeoutInterval = 120
    }

    public func streamChat(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>
    {
        guard let messagesURL = URL(string: "\(baseURL)/messages") else {
            throw ProviderError.requestFailed("invalid messages URL: \(baseURL)/messages")
        }
        var httpRequest = URLRequest(url: messagesURL)
        httpRequest.httpMethod = "POST"
        makeMessagesHTTPHeaders(&httpRequest)
        httpRequest.httpBody = try JSONCoding.encode(AnthropicFormatMapper.openAIRequestToAnthropic(
            request,
            stream: true
        ))

        let (lineStream, response) = try await chatTransport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("Anthropic stream failed (HTTP \(code))")
        }

        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)
        let model = request.model

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await processAnthropicChatChunks(
                        lineStream, continuation: continuation, id: id, created: created, model: model
                    )
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func processAnthropicChatChunks(
        _ lineStream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error>.Continuation,
        id: String, created: Int64, model: String
    ) async throws {
        var finishReason: String?
        for try await line in lineStream {
            guard let payload = SSELineParser.payload(from: line), let event = try? JSONCoding.decode(
                AnthropicStreamEvent.self,
                from: payload
            ) else { continue }

            switch event.type {
            case "content_block_delta":
                if let text = event.delta?.text, !text.isEmpty {
                    continuation.yield(OpenAIModels.ChatCompletionChunk(
                        id: id, created: created, model: model,
                        choices: [OpenAIModels.ChunkChoice(
                            index: 0,
                            delta: OpenAIModels.Delta(content: text)
                        )]
                    ))
                }
            case "message_delta":
                finishReason = event.delta?.stopReason
                    .map { $0 == "end_turn" ? "stop" : $0 == "max_tokens" ? "length" : $0 }
            case "message_stop":
                continuation.yield(OpenAIModels.ChatCompletionChunk(
                    id: id, created: created, model: model,
                    choices: [OpenAIModels.ChunkChoice(
                        index: 0,
                        delta: OpenAIModels.Delta(),
                        finishReason: finishReason ?? "stop"
                    )]
                ))
                continuation.finish()
                return
            default:
                break
            }
        }
        continuation.finish()
    }

    public func streamNormalizedEvents(request: OpenAIModels
        .ChatCompletionRequest) async throws -> AsyncThrowingStream<NormalizedStreamEvent, Error>
    {
        guard let messagesURL = URL(string: "\(baseURL)/messages") else {
            throw ProviderError.requestFailed("invalid messages URL: \(baseURL)/messages")
        }
        var httpRequest = URLRequest(url: messagesURL)
        httpRequest.httpMethod = "POST"
        makeMessagesHTTPHeaders(&httpRequest)
        httpRequest.httpBody = try JSONCoding.encode(AnthropicFormatMapper.openAIRequestToAnthropic(
            request,
            stream: true
        ))

        let (lineStream, response) = try await chatTransport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("Anthropic stream failed (HTTP \(code))")
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await processAnthropicStreamEvents(lineStream, continuation: continuation)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func processAnthropicStreamEvents(
        _ lineStream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation
    ) async throws {
        var finishReason: String?
        var toolNameByIndex: [Int: String] = [:]
        var toolArgsByIndex: [Int: String] = [:]
        for try await line in lineStream {
            guard let payload = SSELineParser.payload(from: line), let event = try? JSONCoding.decode(
                AnthropicStreamEvent.self,
                from: payload
            ) else { continue }
            switch event.type {
            case "content_block_start":
                if
                    let index = event.index, event.contentBlock?.type == "tool_use",
                    let toolName = event.contentBlock?.name
                {
                    toolNameByIndex[index] = toolName
                    toolArgsByIndex[index] = ""
                }
            case "content_block_delta":
                yieldAnthropicDelta(event, continuation: continuation, toolArgsByIndex: &toolArgsByIndex)
            case "content_block_stop":
                if let index = event.index, let toolName = toolNameByIndex[index] {
                    let argsJSON = toolArgsByIndex[index] ?? "{}"
                    continuation.yield(.toolInvocation(name: toolName, argsJSON: argsJSON))
                    toolNameByIndex.removeValue(forKey: index)
                    toolArgsByIndex.removeValue(forKey: index)
                }
            case "message_delta":
                finishReason = event.delta?.stopReason.map {
                    $0 == "end_turn" ? "stop" : $0 == "max_tokens" ? "length" : $0
                }
            case "message_stop":
                continuation.yield(.finish(reason: finishReason))
                continuation.finish()
                return
            default:
                break
            }
        }
        continuation.finish()
    }

    private func yieldAnthropicDelta(
        _ event: AnthropicStreamEvent,
        continuation: AsyncThrowingStream<NormalizedStreamEvent, Error>.Continuation,
        toolArgsByIndex: inout [Int: String]
    ) {
        guard let deltaType = event.delta?.type else { return }
        if
            deltaType == "thinking_delta", let thinking = event.delta?.thinking,
            !thinking.isEmpty
        {
            continuation.yield(.reasoning(thinking))
        } else if deltaType == "text_delta", let text = event.delta?.text, !text.isEmpty {
            continuation.yield(.content(text))
        } else if
            deltaType == "input_json_delta", let index = event.index,
            let partial = event.delta?.partialJson
        {
            toolArgsByIndex[index, default: ""] += partial
        }
    }
}

private struct AnthropicModelsListResponse: Decodable {
    let data: [AnthropicModelEntry]
}

private struct AnthropicModelEntry: Decodable {
    let id: String
}

private struct AnthropicContentBlock: Decodable {
    let type: String
    let name: String?
}

private struct AnthropicStreamEvent: Decodable {
    let type: String
    let index: Int?
    let delta: AnthropicStreamDelta?
    let contentBlock: AnthropicContentBlock?

    enum CodingKeys: String, CodingKey {
        case type, index, delta
        case contentBlock = "content_block"
    }
}

private struct AnthropicStreamDelta: Decodable {
    let type: String?
    let text: String?
    let thinking: String?
    let stopReason: String?
    let partialJson: String?

    enum CodingKeys: String, CodingKey {
        case type, text, thinking
        case stopReason = "stop_reason"
        case partialJson = "partial_json"
    }
}
