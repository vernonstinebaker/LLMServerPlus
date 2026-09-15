import Foundation

public enum GeminiModels {
    public struct GenerateContentRequest: Codable, Sendable {
        public let contents: [Content]
        public let systemInstruction: Content?
        public let generationConfig: GenerationConfig?
        public let tools: [Tool]?
        public let toolConfig: ToolConfig?

        private enum CodingKeys: String, CodingKey {
            case contents
            case systemInstruction = "system_instruction"
            case generationConfig
            case tools
            case toolConfig = "tool_config"
        }

        public init(
            contents: [Content],
            systemInstruction: Content? = nil,
            generationConfig: GenerationConfig? = nil,
            tools: [Tool]? = nil,
            toolConfig: ToolConfig? = nil
        ) {
            self.contents = contents
            self.systemInstruction = systemInstruction
            self.generationConfig = generationConfig
            self.tools = tools
            self.toolConfig = toolConfig
        }
    }

    public struct Tool: Codable, Sendable {
        public let functionDeclarations: [FunctionDeclaration]?

        private enum CodingKeys: String, CodingKey {
            case functionDeclarations = "function_declarations"
        }

        public init(functionDeclarations: [FunctionDeclaration]? = nil) {
            self.functionDeclarations = functionDeclarations
        }
    }

    public struct FunctionDeclaration: Codable, Sendable {
        public let name: String
        public let description: String?
        public let parameters: JSONValue?

        public init(name: String, description: String? = nil, parameters: JSONValue? = nil) {
            self.name = name
            self.description = description
            self.parameters = parameters
        }
    }

    public struct ToolConfig: Codable, Sendable {
        public let functionCallingConfig: FunctionCallingConfig?

        private enum CodingKeys: String, CodingKey {
            case functionCallingConfig = "function_calling_config"
        }

        public init(functionCallingConfig: FunctionCallingConfig? = nil) {
            self.functionCallingConfig = functionCallingConfig
        }
    }

    public struct FunctionCallingConfig: Codable, Sendable {
        public let mode: String?
        public let allowedFunctionNames: [String]?

        private enum CodingKeys: String, CodingKey {
            case mode
            case allowedFunctionNames = "allowed_function_names"
        }

        public init(mode: String? = nil, allowedFunctionNames: [String]? = nil) {
            self.mode = mode
            self.allowedFunctionNames = allowedFunctionNames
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
        public let topK: Double?
        public let maxOutputTokens: Int?
        public let stopSequences: [String]?

        private enum CodingKeys: String, CodingKey {
            case temperature
            case topP
            case topK
            case maxOutputTokens
            case stopSequences
        }

        public init(
            temperature: Double? = nil,
            topP: Double? = nil,
            topK: Double? = nil,
            maxOutputTokens: Int? = nil,
            stopSequences: [String]? = nil
        ) {
            self.temperature = temperature
            self.topP = topP
            self.topK = topK
            self.maxOutputTokens = maxOutputTokens
            self.stopSequences = stopSequences
        }

        public func with(topK newTopK: Int) -> GenerationConfig {
            GenerationConfig(
                temperature: temperature,
                topP: topP,
                topK: Double(newTopK),
                maxOutputTokens: maxOutputTokens,
                stopSequences: stopSequences
            )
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
