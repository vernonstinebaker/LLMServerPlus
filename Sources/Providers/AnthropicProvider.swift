import Foundation
import LLMServerModels

public struct AnthropicProvider: ProviderService {
    public let providerName: String
    private let baseURL: String
    private let apiKey: String
    private let transport: any HTTPTransport

    public init(baseURL: String, apiKey: String, name: String = "anthropic", transport: (any HTTPTransport)? = nil) {
        self.providerName = name
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.apiKey = apiKey
        self.transport = transport ?? OpenAIProvider.makePooledSession()
    }

    public func listModels() async throws -> [ModelInfo] {
        var request = URLRequest(url: URL(string: "\(baseURL)/models")!)
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        request.timeoutInterval = 30

        let (data, response) = try await transport.data(for: request)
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
        )}
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        var httpRequest = URLRequest(url: URL(string: "\(baseURL)/messages")!)
        httpRequest.httpMethod = "POST"
        httpRequest.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        httpRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        httpRequest.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        httpRequest.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        httpRequest.timeoutInterval = 120
        httpRequest.httpBody = try JSONCoding.encode(openAIToAnthropic(request, stream: false))

        let (data, response) = try await transport.data(for: httpRequest)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.requestFailed("No HTTP response")
        }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "unknown"
            throw ProviderError.requestFailed("Anthropic chat failed (HTTP \(http.statusCode)): \(body.prefix(200))")
        }

        let anthropicResponse = try JSONCoding.decode(AnthropicMessagesResponse.self, from: data)
        return anthropicToOpenAI(anthropicResponse, model: request.model)
    }

    public func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        var httpRequest = URLRequest(url: URL(string: "\(baseURL)/messages")!)
        httpRequest.httpMethod = "POST"
        httpRequest.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        httpRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        httpRequest.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        httpRequest.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        httpRequest.timeoutInterval = 120
        httpRequest.httpBody = try JSONCoding.encode(openAIToAnthropic(request, stream: true))

        let (lineStream, response) = try await transport.byteStream(for: httpRequest)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderError.requestFailed("Anthropic stream failed (HTTP \(code))")
        }

        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int64(Date().timeIntervalSince1970)
        let model = request.model

        return AsyncThrowingStream { continuation in
            Task {
                do {
                    let dataPrefix = Data([100, 97, 116, 97, 58, 32]) // "data: "
                    var finishReason: String? = nil
                    for try await line in lineStream {
                        guard line.starts(with: dataPrefix) else { continue }
                        let payloadData = line.dropFirst(6)
                        guard let event = try? JSONCoding.decode(AnthropicStreamEvent.self, from: payloadData)
                        else { continue }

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
                            finishReason = event.delta?.stopReason.map { $0 == "end_turn" ? "stop" : $0 == "max_tokens" ? "length" : $0 }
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
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    // MARK: - Format Conversion

    private func openAIToAnthropic(_ request: OpenAIModels.ChatCompletionRequest, stream: Bool) -> AnthropicMessagesRequest {
        var system: String? = nil
        var messages: [AnthropicMessage] = []

        for msg in request.messages {
            if msg.role == "system" {
                let text: String
                switch msg.content {
                case .text(let t): text = t
                case .parts(let p): text = p.compactMap(\.text).joined(separator: "\n")
                case .none: text = ""
                }
                system = (system.map { $0 + "\n" } ?? "") + text
            } else {
                let content: AnthropicMessageContent
                switch msg.content {
                case .text(let t):
                    content = .text(t)
                case .parts(let p):
                    content = .text(p.compactMap(\.text).joined(separator: "\n"))
                case .none:
                    content = .text("")
                }
                messages.append(AnthropicMessage(role: msg.role, content: content))
            }
        }

        return AnthropicMessagesRequest(
            model: request.model,
            messages: messages,
            system: system,
            maxTokens: request.maxTokens ?? 1024,
            temperature: request.temperature,
            topP: request.topP,
            stopSequences: request.stop,
            stream: stream
        )
    }

    private func anthropicToOpenAI(_ response: AnthropicMessagesResponse, model: String) -> OpenAIModels.ChatCompletionResponse {
        let text = response.content.compactMap { block -> String? in
            if block.type == "text" { return block.text }
            return nil
        }.joined(separator: "\n")

        let finishReason: String = switch response.stopReason {
        case "end_turn": "stop"
        case "max_tokens": "length"
        case .some(let r): r
        case .none: "stop"
        }

        return OpenAIModels.ChatCompletionResponse(
            id: "chatcmpl-\(UUID().uuidString.prefix(8))",
            created: Int64(Date().timeIntervalSince1970),
            model: model,
            choices: [OpenAIModels.Choice(
                index: 0,
                message: OpenAIModels.ChatMessage(role: "assistant", content: .text(text)),
                finishReason: finishReason
            )],
            usage: response.usage.map { u in
                OpenAIModels.Usage(
                    promptTokens: u.inputTokens,
                    completionTokens: u.outputTokens,
                    totalTokens: u.inputTokens + u.outputTokens
                )
            }
        )
    }
}

// MARK: - Anthropic API Types

private struct AnthropicModelsListResponse: Decodable {
    let data: [AnthropicModelEntry]
}

private struct AnthropicModelEntry: Decodable {
    let id: String
}

private enum AnthropicMessageContent: Encodable {
    case text(String)

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let t): try container.encode(t)
        }
    }
}

private struct AnthropicMessage: Encodable {
    let role: String
    let content: AnthropicMessageContent
}

private struct AnthropicMessagesRequest: Encodable {
    let model: String
    let messages: [AnthropicMessage]
    let system: String?
    let maxTokens: Int
    let temperature: Double?
    let topP: Double?
    let stopSequences: [String]?
    let stream: Bool

    enum CodingKeys: String, CodingKey {
        case model, messages, system, temperature, stream
        case maxTokens = "max_tokens"
        case topP = "top_p"
        case stopSequences = "stop_sequences"
    }
}

private struct AnthropicMessagesResponse: Decodable {
    let id: String
    let model: String
    let content: [AnthropicContentBlock]
    let stopReason: String?
    let usage: AnthropicUsage?

    enum CodingKeys: String, CodingKey {
        case id, model, content, usage
        case stopReason = "stop_reason"
    }
}

private struct AnthropicContentBlock: Decodable {
    let type: String
    let text: String?
}

private struct AnthropicUsage: Decodable {
    let inputTokens: Int
    let outputTokens: Int

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
    }
}

private struct AnthropicStreamEvent: Decodable {
    let type: String
    let delta: AnthropicStreamDelta?
}

private struct AnthropicStreamDelta: Decodable {
    let type: String?
    let text: String?
    let stopReason: String?

    enum CodingKeys: String, CodingKey {
        case type, text
        case stopReason = "stop_reason"
    }
}
