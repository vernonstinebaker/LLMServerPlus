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
        case tools
        case reasoning
    }

    private struct FeatureSupport: Decodable {
        let supported: Bool?
    }

    private static func nestedSupport(
        _ key: CodingKeys,
        in container: KeyedDecodingContainer<CodingKeys>
    ) -> Bool? {
        let support = (try? container.decodeIfPresent(FeatureSupport.self, forKey: key)).flatMap(\.self)
        return support?.supported
    }

    /// Vendors publish their own capability shapes (OpenCode Go uses
    /// `{"tools": {"supported": true}, "reasoning": {...}}`). Decode
    /// tolerantly: every field falls back to its default and the nested
    /// vendor keys are mapped where they carry the same meaning.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        textGeneration = try container.decodeIfPresent(Bool.self, forKey: .textGeneration) ?? true
        visionInput = try container.decodeIfPresent(Bool.self, forKey: .visionInput) ?? false
        embeddings = try container.decodeIfPresent(Bool.self, forKey: .embeddings) ?? false
        toolCalling = try container.decodeIfPresent(Bool.self, forKey: .toolCalling)
            ?? Self.nestedSupport(.tools, in: container)
            ?? false
        thinking = try container.decodeIfPresent(Bool.self, forKey: .thinking)
            ?? Self.nestedSupport(.reasoning, in: container)
            ?? false
        speculativeDecoding = try container.decodeIfPresent(Bool.self, forKey: .speculativeDecoding) ?? true
        kvQuantization = try container.decodeIfPresent(Bool.self, forKey: .kvQuantization) ?? true
        foundationModelsEligible = try container.decodeIfPresent(
            Bool.self,
            forKey: .foundationModelsEligible
        ) ?? false
        coreAIEligible = try container.decodeIfPresent(Bool.self, forKey: .coreAIEligible) ?? false
        unsupportedReason = try container.decodeIfPresent(String.self, forKey: .unsupportedReason)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(textGeneration, forKey: .textGeneration)
        try container.encode(visionInput, forKey: .visionInput)
        try container.encode(embeddings, forKey: .embeddings)
        try container.encode(toolCalling, forKey: .toolCalling)
        try container.encode(thinking, forKey: .thinking)
        try container.encode(speculativeDecoding, forKey: .speculativeDecoding)
        try container.encode(kvQuantization, forKey: .kvQuantization)
        try container.encode(foundationModelsEligible, forKey: .foundationModelsEligible)
        try container.encode(coreAIEligible, forKey: .coreAIEligible)
        try container.encodeIfPresent(unsupportedReason, forKey: .unsupportedReason)
    }
}
