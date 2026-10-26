import Foundation
@preconcurrency import MLXLMCommon

/// Owns one `ChatSession` per `(model, session id)` so a multi-turn client can
/// reuse the KV prefix the previous turn left in the cache.
///
/// The store serializes turns per session. A concurrent turn or a transcript
/// that does not extend the recorded history falls back to the stateless path.
actor SessionCache {
    private struct Entry {
        let session: ChatSession
        var history: [SessionMessageSignature]
        var lastUsed: Date
        var busy: Bool
    }

    private var entries: [String: Entry] = [:]
    private let maxEntries: Int
    #if DEBUG || ENABLE_TESTING
        private(set) var lastReuse = false
        private(set) var lastHistoryCount = 0
        private(set) var lastOutcome = "none"
    #endif

    init(maxEntries: Int) {
        self.maxEntries = max(1, maxEntries)
    }

    static func key(modelName: String, sessionId: String) -> String {
        "\(modelName)|\(sessionId)"
    }

    static func signature(for message: MLXLMCommon.Chat.Message) -> SessionMessageSignature {
        SessionMessageSignature(
            role: message.role.rawValue,
            content: message.content,
            imageCount: message.images.count,
            videoCount: message.videos.count,
            audioCount: message.audios.count,
            hasTool: message.tool != nil
        )
    }

    func stream(
        key: String,
        container: ModelContainer,
        incoming: [MLXLMCommon.Chat.Message],
        parameters: GenerateParameters,
        additionalContext: [String: any Sendable]?
    ) async -> AsyncThrowingStream<Generation, Error>? {
        guard let last = incoming.last, last.role == .user else {
            #if DEBUG || ENABLE_TESTING
                lastOutcome = "last-not-user"
            #endif
            return nil
        }
        let signatures = incoming.map(Self.signature)

        if var entry = entries[key] {
            guard !entry.busy else {
                #if DEBUG || ENABLE_TESTING
                    lastOutcome = "busy"
                #endif
                return nil
            }
            if
                let start = SessionPrefixPlanner.suffixStart(
                    previous: entry.history,
                    incoming: signatures
                )
            {
                #if DEBUG || ENABLE_TESTING
                    lastReuse = true
                    lastHistoryCount = entry.history.count
                    lastOutcome = "reuse"
                #endif
                entry.session.generateParameters = parameters
                entry.session.additionalContext = additionalContext
                entry.busy = true
                entry.lastUsed = Date()
                entries[key] = entry
                return entry.session.streamDetails(to: Array(incoming[start...]))
            }
            #if DEBUG || ENABLE_TESTING
                lastOutcome = "diverged"
            #endif
            entries.removeValue(forKey: key)
            await entry.session.clear()
        }

        #if DEBUG || ENABLE_TESTING
            lastReuse = false
            lastHistoryCount = 0
            lastOutcome = "new"
        #endif
        let historyCount = incoming.count - 1
        let session = ChatSession(
            container,
            history: Array(incoming.prefix(historyCount)),
            generateParameters: parameters,
            additionalContext: additionalContext
        )
        entries[key] = Entry(
            session: session,
            history: signatures,
            lastUsed: Date(),
            busy: true
        )
        await evictIfNeeded(except: key)
        return session.streamDetails(to: [incoming[historyCount]])
    }

    #if DEBUG || ENABLE_TESTING
        func debugLastReuse() -> Bool {
            lastReuse
        }

        func debugLastHistoryCount() -> Int {
            lastHistoryCount
        }

        func debugLastOutcome() -> String {
            lastOutcome
        }

        func debugHistory(key: String) -> [SessionMessageSignature] {
            entries[key]?.history ?? []
        }
    #endif

    func finish(key: String, assistantText: String) {
        guard var entry = entries[key] else { return }
        entry.busy = false
        entry.lastUsed = Date()
        if !assistantText.isEmpty {
            entry.history.append(
                SessionMessageSignature(role: "assistant", content: assistantText)
            )
        }
        entries[key] = entry
    }

    func fail(key: String) async {
        guard let entry = entries.removeValue(forKey: key) else { return }
        await entry.session.clear()
    }

    func clearModel(_ modelName: String) async {
        let prefix = "\(modelName)|"
        let keys = entries.keys.filter { $0.hasPrefix(prefix) }
        for key in keys {
            guard let entry = entries.removeValue(forKey: key) else { continue }
            await entry.session.clear()
        }
    }

    private func evictIfNeeded(except key: String) async {
        while entries.count > maxEntries {
            let victim = entries
                .filter { $0.key != key }
                .min { $0.value.lastUsed < $1.value.lastUsed }?
                .key
            guard let victim, let entry = entries.removeValue(forKey: victim) else { return }
            await entry.session.clear()
        }
    }
}
