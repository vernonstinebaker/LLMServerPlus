import Foundation

public enum GeminiModels {
    public struct GenerateContentRequest: Codable, Sendable {
        public let contents: [Content]
        public let systemInstruction: Content?
        public let generationConfig: GenerationConfig?

        private enum CodingKeys: String, CodingKey {
            case contents
            case systemInstruction = "system_instruction"
            case generationConfig
        }

        public init(contents: [Content], systemInstruction: Content? = nil, generationConfig: GenerationConfig? = nil) {
            self.contents = contents
            self.systemInstruction = systemInstruction
            self.generationConfig = generationConfig
        }
    }

    public struct Content: Codable, Sendable {
        public let role: String?
        public let parts: [Part]

        public init(role: String? = nil, parts: [Part]) {
            self.role = role
            self.parts = parts
        }
    }

    public struct FunctionCall: Codable, Sendable {
        public let name: String
        public let args: String?

        private enum CodingKeys: String, CodingKey {
            case name
            case args
        }

        public init(name: String, args: String? = nil) {
            self.name = name
            self.args = args
        }
    }

    public struct Part: Codable, Sendable {
        public let text: String?
        public let thought: Bool?
        public let functionCall: FunctionCall?

        private enum CodingKeys: String, CodingKey {
            case text
            case thought
            case functionCall = "function_call"
        }

        public init(text: String? = nil, thought: Bool? = nil, functionCall: FunctionCall? = nil) {
            self.text = text
            self.thought = thought
            self.functionCall = functionCall
        }
    }

    public struct GenerationConfig: Codable, Sendable {
        public let temperature: Double?
        public let topP: Double?
        public let maxOutputTokens: Int?
        public let stopSequences: [String]?

        private enum CodingKeys: String, CodingKey {
            case temperature
            case topP
            case maxOutputTokens
            case stopSequences
        }

        public init(
            temperature: Double? = nil,
            topP: Double? = nil,
            maxOutputTokens: Int? = nil,
            stopSequences: [String]? = nil
        ) {
            self.temperature = temperature
            self.topP = topP
            self.maxOutputTokens = maxOutputTokens
            self.stopSequences = stopSequences
        }
    }

    public struct GenerateContentResponse: Codable, Sendable {
        public let candidates: [Candidate]?
        public let usageMetadata: UsageMetadata?

        public init(candidates: [Candidate]? = nil, usageMetadata: UsageMetadata? = nil) {
            self.candidates = candidates
            self.usageMetadata = usageMetadata
        }
    }

    public struct Candidate: Codable, Sendable {
        public let content: Content?
        public let finishReason: String?

        private enum CodingKeys: String, CodingKey {
            case content
            case finishReason
        }

        public init(content: Content? = nil, finishReason: String? = nil) {
            self.content = content
            self.finishReason = finishReason
        }
    }

    public struct UsageMetadata: Codable, Sendable {
        public let promptTokenCount: Int?
        public let candidatesTokenCount: Int?
        public let totalTokenCount: Int?

        public init(promptTokenCount: Int? = nil, candidatesTokenCount: Int? = nil, totalTokenCount: Int? = nil) {
            self.promptTokenCount = promptTokenCount
            self.candidatesTokenCount = candidatesTokenCount
            self.totalTokenCount = totalTokenCount
        }
    }

    public struct StreamChunk: Codable, Sendable {
        public let candidates: [Candidate]?
        public let usageMetadata: UsageMetadata?

        public init(candidates: [Candidate]? = nil, usageMetadata: UsageMetadata? = nil) {
            self.candidates = candidates
            self.usageMetadata = usageMetadata
        }
    }
}
