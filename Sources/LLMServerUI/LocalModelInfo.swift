import Foundation

public struct LocalModelInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let sizeBytes: Int64
    public let isRemote: Bool

    public init(id: String, name: String, path: String, sizeBytes: Int64, isRemote: Bool = false) {
        self.id = id
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.isRemote = isRemote
    }

    public var formattedSize: String {
        let gb = Double(sizeBytes) / 1_073_741_824
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        let mb = Double(sizeBytes) / 1_048_576
        if mb >= 1 { return String(format: "%.0f MB", mb) }
        if sizeBytes == 0 { return "" }
        return "\(sizeBytes / 1024) KB"
    }

    public var provider: String {
        guard let slash = name.firstIndex(of: "/") else { return "Other" }
        return String(name[..<slash])
    }

    public var shortName: String {
        guard let slash = name.firstIndex(of: "/") else { return name }
        return String(name[name.index(after: slash)...])
    }
}
