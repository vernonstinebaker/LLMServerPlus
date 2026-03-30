import LLMServerModels

public actor RequestLogStore {
    private var entries: [RequestLogEntry] = []
    private let maxEntries: Int

    public init(maxEntries: Int = 500) {
        self.maxEntries = maxEntries
    }

    public func append(_ entry: RequestLogEntry) {
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    public func allEntries() -> [RequestLogEntry] {
        entries
    }

    public func clear() {
        entries.removeAll()
    }
}
