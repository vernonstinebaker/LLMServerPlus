import Foundation

public struct MemoryFitEstimate: Codable, Sendable, Equatable, Hashable {
    public enum Status: String, Codable, Sendable, Equatable, Hashable {
        case fits
        case tight
        case doesNotFit = "does_not_fit"
    }

    public let status: Status
    public let estimatedUsageBytes: Int64
    public let availableMemoryBytes: Int64

    public init(status: Status, estimatedUsageBytes: Int64, availableMemoryBytes: Int64) {
        self.status = status
        self.estimatedUsageBytes = estimatedUsageBytes
        self.availableMemoryBytes = availableMemoryBytes
    }

    public static func estimate(
        modelWeightsBytes: Int64,
        quantizationBits: Int?,
        availableMemoryBytes: Int64,
        wiredLimitBytes: Int64?
    ) -> MemoryFitEstimate {
        let effectiveAvailable = wiredLimitBytes ?? availableMemoryBytes

        let overheadFactor = switch quantizationBits {
        case nil: 1.0
        case let bits? where bits <= 2: 1.3
        case let bits? where bits <= 4: 1.2
        case let bits? where bits <= 8: 1.1
        default: 1.05
        }

        let estimatedUsage = Int64(Double(modelWeightsBytes) * overheadFactor)

        let status: Status = if estimatedUsage > effectiveAvailable {
            .doesNotFit
        } else if Double(estimatedUsage) > Double(effectiveAvailable) * 0.8 {
            .tight
        } else {
            .fits
        }

        return MemoryFitEstimate(
            status: status,
            estimatedUsageBytes: estimatedUsage,
            availableMemoryBytes: effectiveAvailable
        )
    }
}

public struct ModelInfo: Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let path: String
    public let sizeBytes: Int64
    public let format: Format
    public let contextLength: Int64?
    public let capabilities: ModelCapabilities
    public let quantizationBits: Int?
    public let modificationDate: Date?
    public let memoryFit: MemoryFitEstimate?

    public enum Format: String, Codable, Sendable {
        case safetensors
    }

    public init(
        id: String,
        name: String,
        path: String,
        sizeBytes: Int64,
        format: Format = .safetensors,
        contextLength: Int64? = nil,
        capabilities: ModelCapabilities = .textGeneration,
        quantizationBits: Int? = nil,
        modificationDate: Date? = nil,
        memoryFit: MemoryFitEstimate? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.format = format
        self.contextLength = contextLength
        self.capabilities = capabilities
        self.quantizationBits = quantizationBits
        self.modificationDate = modificationDate
        self.memoryFit = memoryFit
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, path, sizeBytes, format
        case contextLength = "context_length"
        case capabilities
        case quantizationBits = "quantization_bits"
        case modificationDate = "modification_date"
        case memoryFit = "memory_fit"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        sizeBytes = try c.decode(Int64.self, forKey: .sizeBytes)
        format = try c.decode(Format.self, forKey: .format)
        contextLength = try c.decodeIfPresent(Int64.self, forKey: .contextLength)
        capabilities = try c.decodeIfPresent(ModelCapabilities.self, forKey: .capabilities) ?? .textGeneration
        quantizationBits = try c.decodeIfPresent(Int.self, forKey: .quantizationBits)
        modificationDate = try c.decodeIfPresent(Date.self, forKey: .modificationDate)
        memoryFit = try c.decodeIfPresent(MemoryFitEstimate.self, forKey: .memoryFit)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(path, forKey: .path)
        try c.encode(sizeBytes, forKey: .sizeBytes)
        try c.encode(format, forKey: .format)
        try c.encodeIfPresent(contextLength, forKey: .contextLength)
        try c.encode(capabilities, forKey: .capabilities)
        try c.encodeIfPresent(quantizationBits, forKey: .quantizationBits)
        try c.encodeIfPresent(modificationDate, forKey: .modificationDate)
        try c.encodeIfPresent(memoryFit, forKey: .memoryFit)
    }
}
