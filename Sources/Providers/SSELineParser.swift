import Foundation

enum SSELineParser {
    private static let dataPrefixSpace = Data([100, 97, 116, 97, 58, 32])
    private static let dataPrefixNoSpace = Data([100, 97, 116, 97, 58])
    static let donePayload = Data([91, 68, 79, 78, 69, 93])

    static func payload(from line: Data) -> Data? {
        if line.starts(with: dataPrefixSpace) {
            return line.dropFirst(dataPrefixSpace.count)
        }
        if line.starts(with: dataPrefixNoSpace) {
            return line.dropFirst(dataPrefixNoSpace.count)
        }
        return nil
    }
}
