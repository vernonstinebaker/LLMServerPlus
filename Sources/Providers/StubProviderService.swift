import Foundation
import LLMServerModels

public struct StubProviderService: ProviderService {
    public let providerName: String

    public init(providerName: String = "stub") {
        self.providerName = providerName
    }

    public func listModels() async throws -> [ModelInfo] {
        []
    }

    public func completeChat(request: OpenAIModels.ChatCompletionRequest) async throws -> OpenAIModels.ChatCompletionResponse {
        throw ProviderError.notImplemented
    }

    public func streamChat(request: OpenAIModels.ChatCompletionRequest) async throws -> AsyncThrowingStream<OpenAIModels.ChatCompletionChunk, Error> {
        throw ProviderError.notImplemented
    }
}

public enum ProviderError: Error, CustomStringConvertible {
    case notImplemented
    case missingAPIKey(String)
    case requestFailed(String)
    case invalidResponse(String)

    public var description: String {
        switch self {
        case .notImplemented: return "Provider not yet implemented"
        case .missingAPIKey(let name): return "Missing API key for \(name)"
        case .requestFailed(let msg): return "Request failed: \(msg)"
        case .invalidResponse(let msg): return "Invalid response: \(msg)"
        }
    }
}
