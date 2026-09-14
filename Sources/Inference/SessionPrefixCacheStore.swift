import Foundation
import LLMServerModels
import MLXLMCommon

/// A live, session-scoped KV cache. The cache objects are owned by the store
/// and mutated in place by each carried generation, so the entry always
/// reflects the newest conversation state without any extraction step.
///
/// `ledger` is the full rendered token sequence the caches represent (the
/// previous turn's prompt plus the generated tokens). A lookup matches when
/// the ledger is an exact token-prefix of the new rendered prompt — pure
/// append, so hybrid (GDN) layers never need a state rewind.
struct SessionPrefixCacheEntry: @unchecked Sendable {
    let caches: [KVCache]
    var ledger: [Int32]
    var state: LMOutput.State?
    var model: (any LanguageModel)?
}

/// LRU store of live session caches, keyed by (model, cache hint, session).
actor SessionPrefixCacheStore {
    private struct Box {
        var entry: SessionPrefixCacheEntry
        var lastUse: TimeInterval
    }

    private var entries: [String: Box] = [:]
    private var order: [String] = []
    private let capacity: Int

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    /// Returns the live entry when its ledger is an exact token-prefix of
    /// `promptTokens`; the caller then feeds only the suffix.
    func lookup(
        modelKey: String, hint: String, sessionId: String, promptTokens: [Int32]
    ) -> SessionPrefixCacheEntry? {
        let key = Self.entryKey(modelKey: modelKey, hint: hint, sessionId: sessionId)
        guard let box = entries[key], !box.entry.ledger.isEmpty else { return nil }
        let common = Self.commonPrefix(box.entry.ledger, promptTokens)
        guard common == box.entry.ledger.count, common >= 1 else { return nil }
        if let index = order.firstIndex(of: key) {
            order.remove(at: index)
            order.append(key)
        }
        return box.entry
    }

    /// Inserts or refreshes an entry and evicts the least-recently-used ones
    /// beyond the configured capacity.
    func store(
        modelKey: String, hint: String, sessionId: String,
        entry: SessionPrefixCacheEntry
    ) {
        let key = Self.entryKey(modelKey: modelKey, hint: hint, sessionId: sessionId)
        if entries[key] == nil {
            order.append(key)
        }
        entries[key] = Box(
            entry: entry, lastUse: Date.timeIntervalSinceReferenceDate
        )
        while order.count > capacity {
            let evicted = order.removeFirst()
            entries[evicted] = nil
        }
    }

    func removeAll() {
        entries.removeAll()
        order.removeAll()
    }

    static func entryKey(modelKey: String, hint: String, sessionId: String) -> String {
        "\(modelKey)#\(hint)#\(sessionId)"
    }

    static func commonPrefix(_ a: [Int32], _ b: [Int32]) -> Int {
        var count = 0
        while count < a.count, count < b.count, a[count] == b[count] {
            count += 1
        }
        return count
    }
}
