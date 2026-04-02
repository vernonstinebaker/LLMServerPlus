import Foundation

enum SSELineParser {
    private static let dataPrefix = Data([100, 97, 116, 97, 58, 32]) // "data: "
    static let donePayload = Data([91, 68, 79, 78, 69, 93]) // "[DONE]"

    static func payload(from line: Data) -> Data? {
        guard line.starts(with: dataPrefix) else { return nil }
        return line.dropFirst(dataPrefix.count)
    }
}
