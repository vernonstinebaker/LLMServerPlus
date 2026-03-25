import Foundation

public struct ModelInfo: Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let path: String
    public let sizeBytes: Int64
    public let format: Format

    public enum Format: String, Codable, Sendable {
        case safetensors
    }

    public init(id: String, name: String, path: String, sizeBytes: Int64, format: Format = .safetensors) {
        self.id = id
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.format = format
    }
}
