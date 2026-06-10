import Foundation

public struct ModelInfo: Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let path: String
    public let sizeBytes: Int64
    public let format: Format
    public let contextLength: Int64?
    public let capabilities: ModelCapabilities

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
        capabilities: ModelCapabilities = .textGeneration
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.format = format
        self.contextLength = contextLength
        self.capabilities = capabilities
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, path, sizeBytes, format
        case contextLength = "context_length"
        case capabilities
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
    }
}
