public struct ModelCapabilities: Codable, Sendable, Equatable, Hashable {
    public var textGeneration: Bool
    public var visionInput: Bool
    public var embeddings: Bool
    public var toolCalling: Bool
    public var thinking: Bool
    public var speculativeDecoding: Bool
    public var kvQuantization: Bool
    public var foundationModelsEligible: Bool
    public var coreAIEligible: Bool
    public var unsupportedReason: String?

    public static let textGeneration = ModelCapabilities()

    public init(
        textGeneration: Bool = true,
        visionInput: Bool = false,
        embeddings: Bool = false,
        toolCalling: Bool = false,
        thinking: Bool = false,
        speculativeDecoding: Bool = true,
        kvQuantization: Bool = true,
        foundationModelsEligible: Bool = false,
        coreAIEligible: Bool = false,
        unsupportedReason: String? = nil
    ) {
        self.textGeneration = textGeneration
        self.visionInput = visionInput
        self.embeddings = embeddings
        self.toolCalling = toolCalling
        self.thinking = thinking
        self.speculativeDecoding = speculativeDecoding
        self.kvQuantization = kvQuantization
        self.foundationModelsEligible = foundationModelsEligible
        self.coreAIEligible = coreAIEligible
        self.unsupportedReason = unsupportedReason
    }

    private enum CodingKeys: String, CodingKey {
        case textGeneration = "text_generation"
        case visionInput = "vision_input"
        case embeddings
        case toolCalling = "tool_calling"
        case thinking
        case speculativeDecoding = "speculative_decoding"
        case kvQuantization = "kv_quantization"
        case foundationModelsEligible = "foundation_models_eligible"
        case coreAIEligible = "core_ai_eligible"
        case unsupportedReason = "unsupported_reason"
    }
}
