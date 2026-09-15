import Foundation
import LLMServerModels

enum RequestLogFileReader {
    private static let chunkSize = 64 * 1024

    static func loadSuffix(from url: URL, maxEntries: Int) -> (entries: [RequestLogEntry], lineCount: Int) {
        guard maxEntries > 0 else { return ([], lineCount(at: url)) }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return ([], 0) }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd(), fileSize > 0 else { return ([], 0) }
        var offset = fileSize
        var leadingFragment = Data()
        var newestFirst: [Data] = []

        while offset > 0, newestFirst.count < maxEntries {
            let length = min(UInt64(chunkSize), offset)
            offset -= length
            guard
                (try? handle.seek(toOffset: offset)) != nil,
                let chunk = try? handle.read(upToCount: Int(length)) else { break }

            var buffer = chunk
            buffer.append(leadingFragment)
            let lines = splitLines(buffer)
            guard let first = lines.first else { continue }
            leadingFragment = first

            for line in lines.dropFirst().reversed() where !line.isEmpty {
                newestFirst.append(line)
                if newestFirst.count == maxEntries {
                    break
                }
            }
        }

        if offset == 0, !leadingFragment.isEmpty, newestFirst.count < maxEntries {
            newestFirst.append(leadingFragment)
        }

        let entries = newestFirst.reversed().compactMap { line in
            try? JSONCoding.decode(RequestLogEntry.self, from: line)
        }
        return (entries, lineCount(at: url))
    }

    private static func splitLines(_ data: Data) -> [Data] {
        var lines: [Data] = []
        var start = data.startIndex
        for index in data.indices where data[index] == 0x0A {
            lines.append(data[start ..< index])
            start = data.index(after: index)
        }
        lines.append(data[start ..< data.endIndex])
        return lines
    }

    private static func lineCount(at url: URL) -> Int {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? handle.close() }

        var count = 0
        var containsBytes = false
        var endedWithNewline = false
        while let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty {
            containsBytes = true
            count += chunk.reduce(into: 0) { partialResult, byte in
                if byte == 0x0A {
                    partialResult += 1
                }
            }
            endedWithNewline = chunk.last == 0x0A
        }
        return count + (containsBytes && !endedWithNewline ? 1 : 0)
    }
}
