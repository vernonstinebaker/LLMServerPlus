import Foundation
import LLMServerModels

public actor RequestLogStore {
    public static let defaultMaxEntries = 5000

    private var entries: [RequestLogEntry] = []
    private let maxEntries: Int
    private let logFileURL: URL?
    private let shouldCompactPersistedFile: Bool
    private var fileLineCount: Int = 0

    public init(
        maxEntries: Int = RequestLogStore.defaultMaxEntries,
        logFileURL: URL? = nil,
        shouldCompactPersistedFile: Bool = true
    ) {
        self.maxEntries = maxEntries
        self.logFileURL = logFileURL
        self.shouldCompactPersistedFile = shouldCompactPersistedFile
        if let url = logFileURL, let data = try? Data(contentsOf: url) {
            let lines = String(data: data, encoding: .utf8)?
                .components(separatedBy: "\n")
                .filter { !$0.isEmpty } ?? []
            let trimmed = lines.suffix(maxEntries)
            entries = trimmed.compactMap { line in
                try? JSONCoding.decode(RequestLogEntry.self, from: Data(line.utf8))
            }
            fileLineCount = lines.count
        }
    }

    public func append(_ entry: RequestLogEntry) {
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        if let url = logFileURL {
            persistAppend(entry, to: url)
            fileLineCount += 1
            if shouldCompactPersistedFile, fileLineCount > maxEntries * 2 {
                rewriteFile(to: url)
            }
        }
    }

    public func allEntries() -> [RequestLogEntry] {
        entries
    }

    public func clear() {
        entries.removeAll()
        if let url = logFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        fileLineCount = 0
    }

    private func persistAppend(_ entry: RequestLogEntry, to url: URL) {
        guard let line = try? JSONCoding.encodeString(entry) else { return }
        let lineData = Data((line + "\n").utf8)
        if FileManager.default.fileExists(atPath: url.path) {
            if let fh = try? FileHandle(forWritingTo: url) {
                fh.seekToEndOfFile()
                fh.write(lineData)
                try? fh.close()
            }
        } else {
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? lineData.write(to: url, options: .atomic)
        }
    }

    private func rewriteFile(to url: URL) {
        let content = entries.compactMap { try? JSONCoding.encodeString($0) }.joined(separator: "\n") + "\n"
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Data(content.utf8).write(to: url, options: .atomic)
        fileLineCount = entries.count
    }
}
