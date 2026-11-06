import LLMServerModels

struct PrefixCacheTracker: Sendable, Equatable {
    struct LookupOutcome: Sendable, Equatable {
        var sessionHit: Bool
        var sessionMiss: Bool
        var prefixHit: Bool
        var prefixMiss: Bool
    }

    private(set) var sessionHits = 0
    private(set) var sessionMisses = 0
    private(set) var prefixHits = 0
    private(set) var prefixMisses = 0
    private(set) var warmups = 0

    private var sessionEntries: Set<String> = []
    private var prefixEntries: [String: [String]] = [:]

    mutating func recordCarriedOutcome(reused: Bool) {
        if reused {
            prefixHits += 1
        } else {
            prefixMisses += 1
        }
    }

    @discardableResult
    mutating func recordLookup(
        modelName: String,
        sessionId: String?,
        cacheHint: String?
    ) -> LookupOutcome {
        var outcome = LookupOutcome(
            sessionHit: false,
            sessionMiss: false,
            prefixHit: false,
            prefixMiss: false
        )

        if let sessionId {
            let sessionKey = Self.sessionKey(modelName: modelName, sessionId: sessionId)
            if sessionEntries.contains(sessionKey) {
                sessionHits += 1
                outcome.sessionHit = true
                return outcome
            }
            sessionMisses += 1
            outcome.sessionMiss = true
        }

        guard let cacheHint else {
            return outcome
        }

        let prefixes = prefixEntries[modelName] ?? []
        if prefixes.contains(cacheHint) {
            prefixHits += 1
            outcome.prefixHit = true
        } else {
            prefixMisses += 1
            outcome.prefixMiss = true
        }
        return outcome
    }

    mutating func commit(
        modelName: String,
        sessionId: String?,
        cacheHint: String?,
        maxPrefixCachesPerModel: Int
    ) {
        if let sessionId {
            sessionEntries.insert(Self.sessionKey(modelName: modelName, sessionId: sessionId))
        }

        guard let cacheHint else {
            return
        }

        var prefixes = prefixEntries[modelName] ?? []
        if let existingIndex = prefixes.firstIndex(of: cacheHint) {
            prefixes.remove(at: existingIndex)
            prefixes.insert(cacheHint, at: 0)
            prefixEntries[modelName] = prefixes
            return
        }

        warmups += 1
        prefixes.insert(cacheHint, at: 0)
        while prefixes.count > max(1, maxPrefixCachesPerModel) {
            prefixes.removeLast()
        }
        prefixEntries[modelName] = prefixes
    }

    mutating func clear(modelName: String) {
        let prefix = "\(modelName)|"
        sessionEntries = sessionEntries.filter { !$0.hasPrefix(prefix) }
        prefixEntries.removeValue(forKey: modelName)
    }

    func makeStats(invalidations: Int) -> PrefixCacheStats {
        PrefixCacheStats(
            hits: sessionHits + prefixHits,
            misses: sessionMisses + prefixMisses,
            warmups: warmups,
            invalidations: invalidations,
            sessionCacheHits: sessionHits,
            sessionCacheMisses: sessionMisses,
            prefixCacheHits: prefixHits,
            prefixCacheMisses: prefixMisses,
            availability: .authoritative,
            limitation: ""
        )
    }

    private static func sessionKey(modelName: String, sessionId: String) -> String {
        "\(modelName)|\(sessionId)"
    }
}
